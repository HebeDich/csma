import 'package:flutter/material.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../widgets/glass.dart';

/// 客服工作台数据统计看板，对齐 Web 端 StatsPanel / GET /api/agent/stats。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  int _days = 7;
  bool _loading = true;
  String? _error;
  StatsData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Api.getStats(days: _days);
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载统计失败：$e';
      });
    }
  }

  String _pct(double v) => '${(v * 100).toStringAsFixed(1)}%';

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        flexibleSpace: const GlassBar(border: false, child: SizedBox.expand()),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20, color: Color(0xFF1C1C1E)),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text(
          '数据统计',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF1C1C1E)),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF1C1C1E)),
            onPressed: _load,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment<int>(value: 7, label: Text('近 7 天')),
                  ButtonSegment<int>(value: 14, label: Text('近 14 天')),
                  ButtonSegment<int>(value: 30, label: Text('近 30 天')),
                ],
                selected: <int>{_days},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  if (s.isNotEmpty && s.first != _days) {
                    setState(() => _days = s.first);
                    _load();
                  }
                },
              ),
            ),
          ),
        ),
      ),
      body: _loading && d == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
          : _error != null && d == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _load, child: const Text('重试')),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 28),
                    children: [
                      if (_loading) const LinearProgressIndicator(minHeight: 2),
                      if (d != null) ...[
                        _buildLiveCard(d.live),
                        const SizedBox(height: 12),
                        _buildTotalsCard(d.totals, d.range),
                        const SizedBox(height: 12),
                        _buildDailyCard(d.daily),
                        if (d.sites.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _buildSitesCard(d.sites),
                        ],
                        if (d.agents.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _buildAgentsCard(d.agents),
                        ],
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _card(String title, IconData icon, Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: const Color(0xFF2974FF)),
              const SizedBox(width: 6),
              Text(
                title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _metricTile(String label, String value, {Color color = const Color(0xFF111827)}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveCard(StatsLive live) {
    return _card(
      '实时概览',
      Icons.sensors,
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.45,
        children: [
          _metricTile('进行中会话', '${live.openConversations}', color: const Color(0xFF2974FF)),
          _metricTile('待客服回复', '${live.waitingAgent}', color: const Color(0xFFEA580C)),
          _metricTile('未读消息', '${live.unreadAgentTotal}', color: const Color(0xFFDC2626)),
          _metricTile('在线访客', '${live.onlineVisitors}', color: const Color(0xFF059669)),
          _metricTile('在线客服', '${live.onlineAgents}', color: const Color(0xFF059669)),
          _metricTile('访客未读', '${live.unreadVisitorTotal}'),
        ],
      ),
    );
  }

  Widget _buildTotalsCard(StatsTotals t, StatsRange r) {
    final rangeLabel = (r.since.isNotEmpty && r.until.isNotEmpty)
        ? '周期汇总（${r.since} ~ ${r.until}）'
        : '近 $_days 天汇总';
    return _card(
      rangeLabel,
      Icons.analytics_outlined,
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.45,
        children: [
          _metricTile('会话总数', '${t.conversations}'),
          _metricTile('独立访客', '${t.visitors}'),
          _metricTile('已回复率', _pct(t.replyRate), color: const Color(0xFF059669)),
          _metricTile('消息总数', '${t.totalMessages}'),
          _metricTile('访客消息', '${t.visitorMessages}'),
          _metricTile('客服消息', '${t.agentMessages}', color: const Color(0xFF2974FF)),
        ],
      ),
    );
  }

  Widget _buildDailyCard(List<StatsDay> daily) {
    if (daily.isEmpty) {
      return _card(
        '每日趋势',
        Icons.bar_chart,
        const Text('暂无每日统计数据', style: TextStyle(fontSize: 13, color: Color(0xFF9CA3AF))),
      );
    }
    var maxConv = 1;
    for (final row in daily) {
      if (row.conversations > maxConv) maxConv = row.conversations;
    }
    final display = daily.length > 14 ? daily.sublist(daily.length - 14) : daily;
    return _card(
      '每日会话趋势（最近 ${display.length} 天）',
      Icons.bar_chart,
      Column(
        children: [
          for (final row in display.reversed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 78,
                    child: Text(
                      row.date.length >= 10 ? row.date.substring(5, 10) : row.date,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (row.conversations / maxConv).clamp(0.0, 1.0),
                        minHeight: 10,
                        backgroundColor: const Color(0xFFF3F4F6),
                        valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF2974FF)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 82,
                    child: Text(
                      '${row.conversations} 会话 / ${row.visitors} 客',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSitesCard(List<StatsSiteRow> sites) {
    return _card(
      '站点来源排行',
      Icons.language,
      Column(
        children: [
          for (final s in sites.take(10))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.site.isNotEmpty ? s.site : '(未标注站点)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Text(
                    '${s.conversations} 会话 · ${s.visitors} 访客',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAgentsCard(List<StatsAgentRow> agents) {
    return _card(
      '客服工作量',
      Icons.support_agent,
      Column(
        children: [
          for (final a in agents)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      a.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                  Text(
                    '接待 ${a.conversations} · 回复 ${a.replied} · ${a.agentMessages} 条',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
