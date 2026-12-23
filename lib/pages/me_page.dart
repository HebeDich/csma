import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/notification_service.dart';
import '../state/app_state.dart';
import 'history_page.dart';
import 'agents_page.dart';
import 'blocked_visitors_page.dart';
import 'notification_settings_page.dart';
import 'quick_replies_page.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'stats_page.dart';

class MePage extends StatelessWidget {
  const MePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final agent = state.agent;
    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        children: [
          const SizedBox(height: 12),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF4A90FF), Color(0xFF2974FF)],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white24,
                  child: Text(
                    (agent?.nickname.isNotEmpty == true ? agent!.nickname : (agent?.username ?? '?'))[0].toUpperCase(),
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      agent?.nickname.isNotEmpty == true ? agent!.nickname : (agent?.username ?? ''),
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      agent?.role == 'admin' ? '管理员' : '客服',
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _section('服务器'),
          _tile(
            icon: Icons.link,
            title: '后端地址',
            subtitle: state.backendUrl ?? '',
            onTap: () => _confirmSwitch(context),
          ),
          _tile(
            icon: Icons.health_and_safety_outlined,
            title: 'WSS 连接状态',
            subtitle: state.wsAlive ? '已连接' : '已断开',
            trailing: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: state.wsAlive ? Colors.green : Colors.red,
              ),
            ),
          ),
          _section('工作台与管理'),
          _tile(
            icon: Icons.bar_chart_rounded,
            title: '数据统计',
            subtitle: '实时概览、近 7/14/30 天趋势与客服工作量',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StatsPage()),
            ),
          ),
          _tile(
            icon: Icons.search_rounded,
            title: '全局聊天搜索',
            subtitle: '按关键词检索全部历史聊天记录',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SearchPage()),
            ),
          ),
          _tile(
            icon: Icons.bolt_rounded,
            title: '快捷回复管理',
            subtitle: agent?.role == 'admin' ? '管理个人与团队常用话术' : '管理个人常用话术',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const QuickRepliesPage()),
            ),
          ),
          _tile(
            icon: Icons.block_outlined,
            title: '黑名单管理',
            subtitle: '查看已拉黑访客与一键解除拉黑',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const BlockedVisitorsPage()),
            ),
          ),
          _tile(
            icon: Icons.history,
            title: '历史记录',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HistoryPage())),
          ),
          _tile(
            icon: Icons.notifications_active_outlined,
            title: '通知与后台保活',
            subtitle: '国内安卓保活与系统通知权限引导',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NotificationSettingsPage()),
            ),
          ),
          if (agent?.role == 'admin') ...[
            _tile(
              icon: Icons.group,
              title: '客服管理',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AgentsPage())),
            ),
            _tile(
              icon: Icons.settings,
              title: '系统设置',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
            ),
          ],
          const SizedBox(height: 24),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.logout, color: Colors.red),
              label: const Text('退出登录', style: TextStyle(color: Colors.red)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.red),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () => _confirmLogout(context),
            ),
          ),
          // 留足底部高度，避免「退出登录」按钮被底部悬浮 TabBar 遮挡
          const SizedBox(height: 108),
        ],
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
      child: Text(title, style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600)),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return Container(
      color: Colors.white,
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFF2974FF)),
        title: Text(title),
        subtitle: subtitle != null ? Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis) : null,
        trailing: trailing ?? const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  void _confirmSwitch(BuildContext context) {
    final state = context.read<AppState>();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('切换服务器'),
        content: const Text('切换后会自动退出当前账号。确定要切换吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await NotificationService.instance.stopKeepAlive();
              await state.setBackend('');
            },
            child: const Text('切换'),
          ),
        ],
      ),
    );
  }

  void _confirmLogout(BuildContext context) {
    final state = context.read<AppState>();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定要退出吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await NotificationService.instance.stopKeepAlive();
              await state.logout();
            },
            child: const Text('退出'),
          ),
        ],
      ),
    );
  }
}
