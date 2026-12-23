import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

/// 本地通知 + Android 原生前台保活服务 / 系统权限设置引导（单例）。
///
/// - 仅在非 Web 平台工作；Web 端全部方法安全 no-op。
/// - Android 原生 MethodChannel 仅在 `Platform.isAndroid` 调用，其他平台安全 no-op。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  static const MethodChannel _keepAliveChannel = MethodChannel(
    'com.customservice.app/keep_alive',
  );

  /// 新消息通知渠道
  static const String messageChannelId = 'cs_messages';
  static const String messageChannelName = '新消息通知';

  /// 语音来电提醒渠道
  static const String incomingCallChannelId = 'cs_incoming_call';
  static const String incomingCallChannelName = '语音来电提醒';

  /// 固定来电通知 ID（与 KeepAliveService 的 1001 错开）
  static const int incomingCallNotificationId = 2001;
  static const int _keepAliveNotificationId = 1001;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  void Function(String convId)? _onTapConversation;
  VoidCallback? _onTapCall;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  /// 初始化本地通知插件、创建 Android 通知渠道、注册点击与冷启动回调。
  Future<void> init({
    void Function(String convId)? onTapConversation,
    VoidCallback? onTapCall,
  }) async {
    _onTapConversation = onTapConversation;
    _onTapCall = onTapCall;

    if (kIsWeb) return;
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    try {
      await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _handleNotificationResponse,
      );

      if (_isAndroid) {
        final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        if (androidPlugin != null) {
          await androidPlugin.createNotificationChannel(
            const AndroidNotificationChannel(
              messageChannelId,
              messageChannelName,
              description: '收到客户新消息时发出提醒',
              importance: Importance.high,
              playSound: true,
              enableVibration: true,
            ),
          );
          await androidPlugin.createNotificationChannel(
            const AndroidNotificationChannel(
              incomingCallChannelId,
              incomingCallChannelName,
              description: '收到客户语音来电时发出高优先级提醒',
              importance: Importance.max,
              playSound: true,
              enableVibration: true,
            ),
          );
        }
      }

      _initialized = true;

      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null &&
          launchDetails.didNotificationLaunchApp &&
          launchDetails.notificationResponse != null) {
        _handleNotificationResponse(launchDetails.notificationResponse!);
      }
    } catch (_) {
      // 忽略通知初始化异常，避免阻塞 App 启动
    }
  }

  void _handleNotificationResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    if (payload.startsWith('conv:')) {
      final convId = payload.substring(5);
      if (convId.isNotEmpty) {
        _onTapConversation?.call(convId);
      }
    } else if (payload.startsWith('call:')) {
      _onTapCall?.call();
    }
  }

  /// 请求系统通知权限，返回是否已授权。
  Future<bool> requestNotificationPermission() async {
    if (kIsWeb) return false;
    try {
      final status = await Permission.notification.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// 检查系统通知权限是否已授权。
  Future<bool> isNotificationGranted() async {
    if (kIsWeb) return false;
    try {
      return await Permission.notification.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// 弹出/更新会话新消息通知（同一 convId 折叠更新，不同会话互不覆盖）。
  Future<void> showMessageNotification({
    required String convId,
    required String title,
    required String body,
  }) async {
    if (kIsWeb || !_initialized) return;
    try {
      var id = convId.hashCode & 0x7fffffff;
      if (id == incomingCallNotificationId || id == _keepAliveNotificationId) {
        id = (id + 1) & 0x7fffffff;
      }

      const androidDetails = AndroidNotificationDetails(
        messageChannelId,
        messageChannelName,
        channelDescription: '收到客户新消息时发出提醒',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      );

      await _plugin.show(
        id,
        title,
        body,
        details,
        payload: 'conv:$convId',
      );
    } catch (_) {}
  }

  /// 使用固定 ID 2001 弹出高优先级语音来电通知。
  Future<void> showIncomingCallNotification({
    required String callId,
    required String callerName,
  }) async {
    if (kIsWeb || !_initialized) return;
    try {
      const androidDetails = AndroidNotificationDetails(
        incomingCallChannelId,
        incomingCallChannelName,
        channelDescription: '收到客户语音来电时发出高优先级提醒',
        importance: Importance.max,
        priority: Priority.max,
        fullScreenIntent: true,
        category: AndroidNotificationCategory.call,
        playSound: true,
        enableVibration: true,
        ongoing: true,
        autoCancel: true,
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        interruptionLevel: InterruptionLevel.timeSensitive,
      );
      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      );

      final displayCaller = callerName.trim().isEmpty ? '访客' : callerName.trim();
      await _plugin.show(
        incomingCallNotificationId,
        '语音来电',
        '$displayCaller 发起语音通话',
        details,
        payload: 'call:$callId',
      );
    } catch (_) {}
  }

  /// 取消固定 ID 2001 的来电通知。
  Future<void> cancelIncomingCallNotification() async {
    if (kIsWeb || !_initialized) return;
    try {
      await _plugin.cancel(incomingCallNotificationId);
    } catch (_) {}
  }

  /// 启动 Android 原生前台保活服务（非 Android 平台安全 no-op）。
  Future<void> startKeepAlive({String? title, String? text}) async {
    if (!_isAndroid) return;
    try {
      final args = <String, dynamic>{};
      if (title != null && title.isNotEmpty) args['title'] = title;
      if (text != null && text.isNotEmpty) args['text'] = text;
      await _keepAliveChannel.invokeMethod<bool>('startKeepAlive', args);
    } catch (_) {}
  }

  /// 停止 Android 原生前台保活服务。
  Future<void> stopKeepAlive() async {
    if (!_isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>('stopKeepAlive');
    } catch (_) {}
  }

  /// 查询 Android 前台保活服务是否正在运行。
  Future<bool> isKeepAliveRunning() async {
    if (!_isAndroid) return false;
    try {
      final running =
          await _keepAliveChannel.invokeMethod<bool>('isKeepAliveRunning');
      return running ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 同步通话状态到 Android 前台保活服务（通话时申请附加 microphone 类型）。
  Future<void> updateCallForeground(bool inCall) async {
    if (!_isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>(
        'updateCallState',
        {'inCall': inCall},
      );
    } catch (_) {}
  }

  /// 检查当前 App 是否已被加入 Android 电池优化白名单（非 Android 返回 true）。
  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroid) return true;
    try {
      final ignoring = await _keepAliveChannel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      return ignoring ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 引导用户授予忽略电池优化权限（含国产 ROM 多级回退）。
  Future<void> requestIgnoreBatteryOptimizations() async {
    if (!_isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>(
        'requestIgnoreBatteryOptimizations',
      );
    } catch (_) {}
  }

  /// 打开系统应用通知设置页。
  Future<void> openNotificationSettings() async {
    if (!_isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>('openNotificationSettings');
    } catch (_) {}
  }

  /// 打开系统应用详情设置页。
  Future<void> openAppDetailsSettings() async {
    if (!_isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>('openAppDetailsSettings');
    } catch (_) {}
  }
}
