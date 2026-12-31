import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:custom_service_app/api/sound.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sound.dart 提示音与试听逻辑', () {
    late MethodChannel channel;
    late List<Map<String, dynamic>> calls;
    bool throwOnPlay = false;

    setUp(() {
      calls = <Map<String, dynamic>>[];
      throwOnPlay = false;
      channel = const MethodChannel('test.notify_sound');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        final args = (call.arguments as Map?)?.cast<String, dynamic>() ??
            <String, dynamic>{};
        calls.add(<String, dynamic>{'method': call.method, ...args});
        if (call.method == 'play' && throwOnPlay) {
          throw PlatformException(code: 'play_failed', message: 'mock failure');
        }
        if (call.method == 'mediaVolume') return 0.8;
        return true;
      });
      debugResetSoundForTest(channel);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('试听 preview:true 不走 500ms 防抖，每次点击都调用原生播放', () async {
      final r1 = await playSound('agent1', preview: true);
      final r2 = await playSound('agent1', preview: true);
      expect(r1, isTrue);
      expect(r2, isTrue);
      final plays = calls.where((c) => c['method'] == 'play').toList();
      expect(plays, hasLength(2));
      expect(plays.first['name'], 'agent1.wav');
      final bytes = plays.first['bytes'];
      expect(bytes, isA<Uint8List>());
      expect((bytes as Uint8List).length, greaterThan(10000));
      expect(plays.first['loop'], isFalse);
    });

    test('业务自动提示音保留 500ms 防抖，防止连发消息叠音', () async {
      await playSound('agent1');
      await playSound('agent1');
      final plays = calls.where((c) => c['method'] == 'play').toList();
      expect(plays, hasLength(1));
    });

    test('静音选项 none 不调用原生播放', () async {
      final ok = await playSound('none', preview: true);
      expect(ok, isTrue);
      expect(calls, isEmpty);
    });

    test('旧音色 key（如 chime）回退到 agent1 资产路径，不静默丢弃', () {
      expect(soundAssetPath('chime'), 'assets/sounds/agent1.wav');
      expect(soundAssetPath('visitor2'), 'assets/sounds/visitor2.wav');
      expect(soundAssetPath('none'), isNull);
    });

    test('原生播放失败时返回 false，试听可以弹错误提示而非静默', () async {
      throwOnPlay = true;
      final ok = await playSound('visitor2', preview: true);
      expect(ok, isFalse);
    });

    test('来电铃声 playRingLoop / stopRingLoop 通过 loop 参数循环播放并停止', () async {
      await playRingLoop();
      await stopRingLoop();
      expect(calls.any((c) => c['method'] == 'play' && c['loop'] == true), isTrue);
      expect(calls.any((c) => c['method'] == 'stop' && c['loop'] == true), isTrue);
    });
  });
}
