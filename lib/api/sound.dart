import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 通知声音库：使用真实录制的 WAV 文件（assets/sounds/）。
///
/// 播放实现改为直接走原生系统播放器（MethodChannel: com.customservice.app/notify_sound）：
///   - Android: NotifySoundPlayer.kt 用系统 MediaPlayer 显式 setAudioAttributes + prepareAsync + start()，
///     绕开 audioplayers_android 5.3.0 的 start() 只写 playbackParams、setSource 内 reset() 覆盖属性、
///     焦点申请失败静默无声三处原生 bug。
///   - iOS: AppDelegate.NotifySoundPlayer 用系统 AVAudioPlayer 播 bundle 内 WAV，并在每次播放前
///     setCategory(.playback, mixWithOthers) + setActive(true)，静音键也能响，接打过语音电话后也能恢复；
///     同时绕开 audioplayers_darwin 6.4/6.5 的 setSourceUrl continuation 崩溃/卡死问题。
///
/// 音色：
///   - agent1/2/3：工作台音色（客服端默认）
///   - visitor1/2/3：访客端音色（访客端默认）
///   - none：静音

class _SoundDef {
  final String label;
  final String? asset; // 相对于 assets/ 的路径；null 表示静音
  const _SoundDef(this.label, this.asset);
}

final Map<String, _SoundDef> _sounds = {
  'agent1':   const _SoundDef('工作台音色 1', 'sounds/agent1.wav'),
  'agent2':   const _SoundDef('工作台音色 2', 'sounds/agent2.wav'),
  'agent3':   const _SoundDef('工作台音色 3', 'sounds/agent3.wav'),
  'visitor1': const _SoundDef('访客端音色 1', 'sounds/visitor1.wav'),
  'visitor2': const _SoundDef('访客端音色 2', 'sounds/visitor2.wav'),
  'visitor3': const _SoundDef('访客端音色 3', 'sounds/visitor3.wav'),
  'none':     const _SoundDef('静音', null),
};

const String _channelName = 'com.customservice.app/notify_sound';
MethodChannel? _channel;

MethodChannel get _soundChannel => _channel ??= const MethodChannel(_channelName);

DateTime _lastPlay = DateTime.fromMillisecondsSinceEpoch(0);

/// 音频字节内存缓存：6 个 wav 共约 1.7MB，读一次常驻内存，原生写盘也只需首次。
final Map<String, Uint8List> _bytesCache = <String, Uint8List>{};

Future<Uint8List> _loadAssetBytes(String assetPath) async {
  final cached = _bytesCache[assetPath];
  if (cached != null) return cached;
  final data = await rootBundle.load(assetPath);
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  _bytesCache[assetPath] = bytes;
  return bytes;
}

/// 500ms 内连续触发只播一次（仅用于业务自动提示音；用户点「试听」不防抖）
const Duration _minGap = Duration(milliseconds: 500);

List<Map<String, String>> listSounds() {
  return _sounds.entries
      .map((e) => {'value': e.key, 'label': e.value.label})
      .toList();
}

/// 解析音色对应的完整 Flutter asset 路径（如 assets/sounds/agent1.wav）。
/// 老数据库里可能存的是 classic/chime 等旧 key → 回退到 agent1（不静默丢弃）。
String? soundAssetPath(String name) {
  final def = _sounds[name] ?? _sounds['agent1'];
  final file = def?.asset;
  if (file == null) return null;
  return 'assets/$file';
}

/// 播放通知提示音。
///
/// 返回 true 表示已成功下发/开始播放（含 `none` 静音与业务防抖跳过）；
/// 返回 false 表示原生播放失败，调用方（如设置页「试听」）可据此给出明确提示，不再静默无声。
///
/// [preview] 为 true 时不走 500ms 防抖（试听要点几次响几次），原生端会停掉上一个提示音再播。
Future<bool> playSound(String name, {bool preview = false}) async {
  if (name.isEmpty || name == 'none') return true;
  final now = DateTime.now();
  if (!preview && now.difference(_lastPlay) < _minGap) return true;

  final asset = soundAssetPath(name);
  if (asset == null) return true;

  try {
    final bytes = await _loadAssetBytes(asset);
    await _soundChannel.invokeMethod<dynamic>('play', <String, dynamic>{
      'name': asset.split('/').last,
      'bytes': bytes,
      'loop': false,
    });
    _lastPlay = now;
    return true;
  } on PlatformException catch (e) {
    debugPrint('playSound failed ($name, preview=$preview): ${e.code} ${e.message}');
    return false;
  } catch (e) {
    // 包含 MissingPluginException 等意外异常：记录但不抛出，避免打断消息处理
    debugPrint('playSound exception ($name, preview=$preview): $e');
    return false;
  }
}

/// 查询当前媒体音量（0 表示媒体音量为 0，此时任何走媒体通道的声音都听不到）。
/// 非支持平台或查询失败返回 null。
Future<double?> getMediaVolume() async {
  try {
    return await _soundChannel.invokeMethod<double>('mediaVolume');
  } catch (_) {
    return null;
  }
}

/// 测试用：重置内部防抖时间戳并注入自定义 MethodChannel。
@visibleForTesting
void debugResetSoundForTest(MethodChannel channel) {
  _channel = channel;
  _lastPlay = DateTime.fromMillisecondsSinceEpoch(0);
  _bytesCache.clear();
}

// ============= 语音来电铃声（循环播放）=============
// 跟普通提示音分离：来电要循环播直到接听/拒绝/超时；普通提示音只响一下。
// 资源：assets/sounds/voice-ring.mp3

bool _ringPlaying = false;

Future<void> playRingLoop() async {
  // 先停旧的（防御性：如果业务上重复调 play）
  await stopRingLoop();
  try {
    final bytes = await _loadAssetBytes('assets/sounds/voice-ring.mp3');
    await _soundChannel.invokeMethod<dynamic>('play', <String, dynamic>{
      'name': 'voice-ring.mp3',
      'bytes': bytes,
      'loop': true,
    });
    _ringPlaying = true;
  } catch (_) {
    _ringPlaying = false;
  }
}

Future<void> stopRingLoop() async {
  if (!_ringPlaying) {
    // 即使本地标志为 false，也通知原生停一次，防止原生端已有残留循环音
    try {
      await _soundChannel.invokeMethod<dynamic>('stop', <String, dynamic>{
        'loop': true,
      });
    } catch (_) {}
    return;
  }
  _ringPlaying = false;
  try {
    await _soundChannel.invokeMethod<dynamic>('stop', <String, dynamic>{
      'loop': true,
    });
  } catch (_) {}
}
