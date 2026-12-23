import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../widgets/glass.dart';

/// 黑名单管理页，对齐 Web 端 GET /api/agent/blocked 与解除拉黑。
class BlockedVisitorsPage extends StatefulWidget {
  const BlockedVisitorsPage({super.key});

  @override
  State<BlockedVisitorsPage> createState() => _BlockedVisitorsPageState();
}

class _BlockedVisitorsPageState extends State<BlockedVisitorsPage> {
  static const int _pageSize = 50;
  final List<BlockedVisitor> _items = [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(refresh: true);
  }

  Future<void> _load({required bool refresh}) async {
    if (refresh) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      if (_loadingMore || _items.length >= _total) return;
      setState(() => _loadingMore = true);
    }
    try {
      final page = await Api.listBlockedVisitors(
        limit: _pageSize,
        offset: refresh ? 0 : _items.length,
      );
      if (!mounted) return;
      setState(() {
        if (refresh) {
          _items
            ..clear()
            ..addAll(page.items);
        } else {
          _items.addAll(page.items);
        }
        _total = page.total;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = '加载黑名单失败：$e';
      });
    }
  }

  Future<void> _unblock(BlockedVisitor item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解除拉黑'),
        content: Text('确认解除对「${item.displayName}」的拉黑吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确认解除')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await Api.setVisitorBlocked(
        item.visitorId,
        blocked: false,
        reason: '',
        blockIp: false,
      );
      if (!mounted) return;
      setState(() {
        _items.removeWhere((e) => e.visitorId == item.visitorId);
        if (_total > 0) _total--;
      });
      context.read<AppState>().refreshConvs();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已解除拉黑'), behavior: SnackBarBehavior.floating),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('解除失败：$e'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
        title: Text(
          _total > 0 ? '黑名单管理 ($_total)' : '黑名单管理',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF1C1C1E)),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF1C1C1E)),
            onPressed: () => _load(refresh: true),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
          : _error != null && _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: () => _load(refresh: true),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(refresh: true),
                  child: _items.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 140),
                            Center(child: Icon(Icons.verified_user_outlined, size: 54, color: Color(0xFF9CA3AF))),
                            SizedBox(height: 10),
                            Center(
                              child: Text(
                                '暂无已拉黑访客',
                                style: TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
                              ),
                            ),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                          itemCount: _items.length + (_items.length < _total ? 1 : 0),
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            if (i == _items.length) {
                              return Center(
                                child: _loadingMore
                                    ? const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : TextButton(
                                        onPressed: () => _load(refresh: false),
                                        child: const Text('加载更多'),
                                      ),
                              );
                            }
                            return _tile(_items[i]);
                          },
                        ),
                ),
    );
  }

  Widget _tile(BlockedVisitor item) {
    final timeStr = item.blockedAt != null
        ? DateFormat('yyyy-MM-dd HH:mm').format(item.blockedAt!)
        : '';
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 19,
            backgroundColor: Color(0xFFFEE2E2),
            child: Icon(Icons.block, size: 18, color: Color(0xFFDC2626)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (item.ipBlocked) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'IP 已封',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                if (item.ip.isNotEmpty)
                  Text('IP：${item.ip}', style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
                if (item.reason.isNotEmpty)
                  Text('原因：${item.reason}', style: const TextStyle(fontSize: 12, color: Color(0xFF374151))),
                if (item.blockedBy.isNotEmpty || timeStr.isNotEmpty)
                  Text(
                    [if (item.blockedBy.isNotEmpty) '操作人：${item.blockedBy}', if (timeStr.isNotEmpty) timeStr]
                        .join(' · '),
                    style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: () => _unblock(item),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: const Color(0xFF059669),
              side: const BorderSide(color: Color(0xFF6EE7B7)),
            ),
            child: const Text('解除', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
