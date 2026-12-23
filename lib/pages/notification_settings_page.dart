import 'package:flutter/material.dart';
import '../api/notification_service.dart';

/// 通知与后台保活设置页：
///   - 实时检测通知权限、电池优化白名单与 Android 前台保活服务状态
///   - 支持一键授权/跳转系统设置及前台保活启停
///   - 附国内主流安卓 ROM（小米/澎湃、华为/鸿蒙、OPPO/ColorOS、vivo/OriginOS）保活指引
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  State<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _togglingKeepAlive = false;
  bool _notificationGranted = false;
  bool _ignoringBattery = false;
  bool _keepAliveRunning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    try {
      final results = await Future.wait<bool>([
        NotificationService.instance.isNotificationGranted(),
        NotificationService.instance.isIgnoringBatteryOptimizations(),
        NotificationService.instance.isKeepAliveRunning(),
      ]);
      if (!mounted) return;
      setState(() {
        _notificationGranted = results[0];
        _ignoringBattery = results[1];
        _keepAliveRunning = results[2];
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _handleNotificationAction() async {
    if (_notificationGranted) {
      await NotificationService.instance.openNotificationSettings();
      return;
    }
    final granted = await NotificationService.instance.requestNotificationPermission();
    if (!granted) {
      await NotificationService.instance.openNotificationSettings();
    }
    await _refreshStatus();
  }

  Future<void> _handleBatteryWhitelist() async {
    await NotificationService.instance.requestIgnoreBatteryOptimizations();
    await _refreshStatus();
  }

  Future<void> _handleKeepAliveToggle(bool enabled) async {
    if (_togglingKeepAlive) return;
    setState(() => _togglingKeepAlive = true);
    try {
      if (enabled) {
        await NotificationService.instance.startKeepAlive();
      } else {
        await NotificationService.instance.stopKeepAlive();
      }
      await _refreshStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _keepAliveRunning ? '已开启前台保活服务' : '已停止前台保活服务',
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _togglingKeepAlive = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('通知与后台保活'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新状态',
            onPressed: _refreshStatus,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refreshStatus,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  _buildStatusBanner(),
                  const SizedBox(height: 16),
                  _buildSectionTitle('实时状态与权限'),
                  const SizedBox(height: 8),
                  _buildPermissionCard(),
                  const SizedBox(height: 12),
                  _buildKeepAliveCard(),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.tune),
                      label: const Text('打开系统应用详情'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        backgroundColor: Colors.white,
                      ),
                      onPressed: () =>
                          NotificationService.instance.openAppDetailsSettings(),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildSectionTitle('国内安卓机后台保活设置指引'),
                  const SizedBox(height: 8),
                  _buildRomGuideCard(),
                ],
              ),
            ),
    );
  }

  Widget _buildStatusBanner() {
    final allReady = _notificationGranted && _ignoringBattery && _keepAliveRunning;
    final color = allReady ? const Color(0xFF16A34A) : const Color(0xFFD97706);
    final bg = allReady ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            allReady ? Icons.verified_user_outlined : Icons.notifications_active_outlined,
            color: color,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  allReady ? '保活与通知配置已就绪' : '建议完善以下权限以防漏接客户消息',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  allReady
                      ? '通知权限、电池白名单与前台保活服务均正常开启，锁屏或切后台时可及时收到消息与语音来电。'
                      : '国内安卓系统默认会限制后台联网与推送，请按下方状态逐项开启，切回本页后会自动刷新状态。',
                  style: TextStyle(fontSize: 12, color: Colors.grey[700], height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          _buildCheckItem(
            icon: Icons.notifications_outlined,
            title: '系统通知权限',
            subtitle: _notificationGranted
                ? '已允许发送新消息与语音来电通知'
                : '未开启，可能导致后台无法收到消息与来电提醒',
            ok: _notificationGranted,
            actionLabel: _notificationGranted ? '打开通知设置' : '去授权',
            onAction: _handleNotificationAction,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _buildCheckItem(
            icon: Icons.battery_saver_outlined,
            title: '忽略电池优化',
            subtitle: _ignoringBattery
                ? '已加入系统电池优化白名单'
                : '未加入白名单，息屏后系统可能休眠断开 WSS 长连',
            ok: _ignoringBattery,
            actionLabel: _ignoringBattery ? '重新检查' : '一键加入电池白名单',
            onAction: _handleBatteryWhitelist,
          ),
        ],
      ),
    );
  }

  Widget _buildCheckItem({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool ok,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    final statusColor = ok ? const Color(0xFF16A34A) : const Color(0xFFEA580C);
    final statusBg = ok ? const Color(0xFFDCFCE7) : const Color(0xFFFFEDD5);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF2974FF)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  ok ? '已开启' : '未开启',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: ok
                ? TextButton(
                    onPressed: onAction,
                    child: Text(actionLabel),
                  )
                : FilledButton.tonal(
                    onPressed: onAction,
                    child: Text(actionLabel),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildKeepAliveCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        secondary: Icon(
          Icons.shield_outlined,
          color: _keepAliveRunning ? const Color(0xFF16A34A) : Colors.grey[600],
        ),
        title: const Text(
          '前台保活服务',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          _keepAliveRunning
              ? '运行中：通知栏常驻以保持客服长连接在线'
              : '已停止：切到后台后长连接可能被系统回收',
          style: TextStyle(fontSize: 12, color: Colors.grey[600]),
        ),
        value: _keepAliveRunning,
        onChanged: _togglingKeepAlive ? null : _handleKeepAliveToggle,
      ),
    );
  }

  Widget _buildRomGuideCard() {
    const guides = [
      (
        '小米 / 澎湃 OS（HyperOS / MIUI）',
        '1. 应用设置 → 应用管理 → 客服工作台 → 开启「自启动」；\n'
            '2. 省电策略选择「无限制」；\n'
            '3. 多任务卡片长按本应用点击「锁定」，开启通知管理中的悬浮通知与铃声。',
      ),
      (
        '华为 / 鸿蒙（HarmonyOS / EMUI）',
        '1. 设置 → 应用和服务 → 应用启动管理 → 找到本应用关闭「自动管理」；\n'
            '2. 手动全部开启「允许自启动」「允许关联启动」「允许后台活动」；\n'
            '3. 通知管理中开启「新消息通知」「语音来电提醒」横幅、锁屏与响铃。',
      ),
      (
        'OPPO / 一加（ColorOS）',
        '1. 应用管理 → 本应用 → 耗电管理 → 开启「允许完全后台行为」与「允许自启动」；\n'
            '2. 最近任务下拉或点击右上角菜单将本应用「锁定」；\n'
            '3. 通知管理中设为高优先级并允许横幅与声音提醒。',
      ),
      (
        'vivo / iQOO（OriginOS）',
        '1. i管家 / 设置 → 应用与权限 → 权限管理 → 开启「自启动」与「后台弹出界面」；\n'
            '2. 电池 → 后台耗电管理 → 选择「允许后台高耗电」；\n'
            '3. 多任务页面下拉本应用加锁，确保通知渠道允许高优先级与铃声。',
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.smartphone_outlined, size: 18, color: Color(0xFF2974FF)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '核心四项：开启自启动 · 后台锁屏保护 · 无限制省电 · 允许高优先级通知与铃声',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey[800],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < guides.length; i++) ...[
            if (i > 0) const Divider(height: 20),
            Text(
              guides[i].$1,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF111827),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              guides[i].$2,
              style: TextStyle(fontSize: 12, color: Colors.grey[700], height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 12,
          color: Colors.grey,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
