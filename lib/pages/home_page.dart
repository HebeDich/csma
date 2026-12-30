import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/notification_service.dart';
import '../app.dart';
import '../state/app_state.dart';
import '../state/voice_controller.dart';
import '../widgets/glass.dart';
import '../widgets/update_prompt.dart';
import '../widgets/voice_call_overlay.dart';
import 'chat_page.dart';
import 'conversations_page.dart';
import 'me_page.dart';

/// 主框架：底部 Tab。
///   - 在线会话
///   - 我的（含切换服务器 / 退出 / 历史 / 设置 / 通知保活 / 客服管理）
///
/// 进入主框架时启动 WSS、本地通知与 Android 前台保活，登出时停止。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _tab = 0;
  AppState? _state;
  bool _inCallForeground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = context.read<AppState>();
      _state = s;
      s.setAppForeground(true);
      s.ensureFreshToken();
      s.startWs();
      s.refreshConvs();
      s.loadAgentSound();
      s.loadFacets();
      s.loadQuickReplies();

      s.onNewMessageNotify = (convId, title, body) {
        NotificationService.instance.showMessageNotification(
          convId: convId,
          title: title,
          body: body,
        );
      };
      s.onIncomingCallNotify = (callId, callerName) {
        NotificationService.instance.showIncomingCallNotification(
          callId: callId,
          callerName: callerName,
        );
      };
      s.onCallEndedNotify = () {
        NotificationService.instance.cancelIncomingCallNotification();
      };
      s.voice.addListener(_onVoiceStateChanged);
      _onVoiceStateChanged();

      _initNotificationsAndKeepAlive();
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) maybeAutoCheckUpdate(context);
      });
    });
  }

  Future<void> _initNotificationsAndKeepAlive() async {
    try {
      await NotificationService.instance.init(
        onTapConversation: _openConvFromNotify,
        onTapCall: _bringToFrontFromCall,
      );
      await NotificationService.instance.requestNotificationPermission();
      await NotificationService.instance.startKeepAlive();
    } catch (_) {
      // 通知权限或前台保活启动失败不阻塞主流程
    }
  }

  void _onVoiceStateChanged() {
    final s = _state;
    if (s == null) return;
    final st = s.voice.state;
    final activeCall = st == VoiceState.talking || st == VoiceState.accepting;
    if (activeCall && !_inCallForeground) {
      _inCallForeground = true;
      NotificationService.instance.updateCallForeground(true);
    } else if (!activeCall &&
        (st == VoiceState.idle || st == VoiceState.ended) &&
        _inCallForeground) {
      _inCallForeground = false;
      NotificationService.instance.updateCallForeground(false);
    }
  }

  Future<void> _openConvFromNotify(String convId) async {
    if (!mounted || convId.isEmpty) return;
    final s = _state ?? context.read<AppState>();
    if (_tab != 0) {
      setState(() => _tab = 0);
    }
    var conv = s.findConvById(convId);
    if (conv == null) {
      await s.refreshConvs();
      if (!mounted) return;
      conv = s.findConvById(convId);
    }
    if (conv == null) return;
    final nav = CustomServiceApp.navigatorKey.currentState;
    if (nav == null) return;
    if (nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
    final target = conv;
    s.openConv(target);
    nav.push(
      MaterialPageRoute(builder: (_) => ChatPage(conv: target)),
    );
  }

  void _bringToFrontFromCall() {
    if (!mounted) return;
    NotificationService.instance.cancelIncomingCallNotification();
    if (_tab != 0) {
      setState(() => _tab = 0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    _state?.setAppForeground(fg);
    if (fg) {
      _state?.ensureFreshToken();
      _state?.refreshConvs();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final s = _state;
    if (s != null) {
      s.onNewMessageNotify = null;
      s.onIncomingCallNotify = null;
      s.onCallEndedNotify = null;
      s.voice.removeListener(_onVoiceStateChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      extendBody: true,
      // Stack：内容 + 浮动玻璃 tab bar + VoiceCallOverlay 都浮在内容之上
      body: Stack(
        children: [
          IndexedStack(
            index: _tab,
            children: const [
              ConversationsPage(),
              MePage(),
            ],
          ),
          // [074] iOS 26 浮动玻璃 tab bar：胶囊形浮在内容上，两边留白 + 柔和阴影
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.of(context).padding.bottom + 10,
            child: Center(child: _floatingTabBar()),
          ),
          const VoiceCallOverlay(),
        ],
      ),
    );
  }

  /// [074] iOS 26 浮动玻璃胶囊 tab bar：选中项是蓝色胶囊（图标+文字），未选中只图标。
  Widget _floatingTabBar() {
    const items = [
      (Icons.chat_bubble_outline, Icons.chat_bubble, '会话'),
      (Icons.person_outline, Icons.person, '我的'),
    ];
    return GlassBar(
      borderRadius: BorderRadius.circular(28),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      shadow: const [
        BoxShadow(color: Color(0x1F000000), blurRadius: 20, offset: Offset(0, 6)),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(items.length, (i) {
          final sel = _tab == i;
          final it = items[i];
          return GestureDetector(
            onTap: () => setState(() => _tab = i),
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              decoration: BoxDecoration(
                color: sel ? const Color(0xFF2974FF) : Colors.transparent,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(sel ? it.$2 : it.$1,
                      size: 20, color: sel ? Colors.white : const Color(0xFF6B7280)),
                  if (sel) ...[
                    const SizedBox(width: 6),
                    Text(it.$3,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}
