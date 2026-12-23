import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/models.dart';
import '../pages/quick_replies_page.dart';
import '../state/app_state.dart';

class QuickReplyAction {
  final QuickReply item;
  final bool sendImmediately;

  const QuickReplyAction({
    required this.item,
    this.sendImmediately = false,
  });
}

class QuickReplySheet extends StatefulWidget {
  final List<QuickReply> items;
  final bool loading;
  final Future<void> Function()? onRefresh;

  const QuickReplySheet({
    super.key,
    required this.items,
    this.loading = false,
    this.onRefresh,
  });

  static Future<QuickReplyAction?> show(
    BuildContext context, {
    required List<QuickReply> items,
    bool loading = false,
    Future<void> Function()? onRefresh,
  }) {
    return showModalBottomSheet<QuickReplyAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => QuickReplySheet(
        items: items,
        loading: loading,
        onRefresh: onRefresh,
      ),
    );
  }

  @override
  State<QuickReplySheet> createState() => _QuickReplySheetState();
}

class _QuickReplySheetState extends State<QuickReplySheet> {
  final _searchCtrl = TextEditingController();
  late List<QuickReply> _items;
  late bool _loading;
  String _scope = 'all'; // 'all' | 'team' | 'personal'
  String _query = '';

  @override
  void initState() {
    super.initState();
    _items = List<QuickReply>.from(widget.items);
    _loading = widget.loading;
  }

  @override
  void didUpdateWidget(covariant QuickReplySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) {
      _items = List<QuickReply>.from(widget.items);
    }
    if (oldWidget.loading != widget.loading) {
      _loading = widget.loading;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleRefresh() async {
    if (_loading || widget.onRefresh == null) return;
    setState(() => _loading = true);
    try {
      await widget.onRefresh!();
      if (!mounted) return;
      try {
        final latest = context.read<AppState>().quickReplies;
        setState(() => _items = List<QuickReply>.from(latest));
      } catch (_) {}
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<QuickReply> get _filteredItems {
    final q = _query.trim().toLowerCase();
    return _items.where((item) {
      if (_scope != 'all' && item.scope != _scope) return false;
      if (q.isEmpty) return true;
      return item.title.toLowerCase().contains(q) ||
          item.content.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  int _countScope(String scope) {
    if (scope == 'all') return _items.length;
    return _items.where((e) => e.scope == scope).length;
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.78;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final list = _filteredItems;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, minHeight: 280),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD1D5DB),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
              child: Row(
                children: [
                  const Icon(Icons.bolt_rounded, size: 20, color: Color(0xFF2974FF)),
                  const SizedBox(width: 6),
                  const Text(
                    '快捷回复',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1C1C1E),
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const QuickRepliesPage()),
                      );
                      if (!mounted) return;
                      try {
                        final latest = context.read<AppState>().quickReplies;
                        setState(() => _items = List<QuickReply>.from(latest));
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.edit_note, size: 18),
                    label: const Text('管理', style: TextStyle(fontSize: 13)),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
                  if (widget.onRefresh != null)
                    IconButton(
                      tooltip: '刷新快捷回复',
                      onPressed: _loading ? null : _handleRefresh,
                      icon: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh, size: 20),
                    ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: '搜索标题或内容…',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF3F4F6),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  _scopeChip('all', '全部', _countScope('all')),
                  const SizedBox(width: 8),
                  _scopeChip('team', '团队', _countScope('team')),
                  const SizedBox(width: 8),
                  _scopeChip('personal', '个人', _countScope('personal')),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: _loading && _items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                    )
                  : list.isEmpty
                      ? _emptyView()
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                          itemBuilder: (_, i) => _replyTile(list[i]),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scopeChip(String value, String label, int count) {
    final selected = _scope == value;
    return ChoiceChip(
      label: Text('$label ($count)', style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) => setState(() => _scope = value),
      visualDensity: VisualDensity.compact,
      selectedColor: const Color(0xFFE0ECFF),
      labelStyle: TextStyle(
        color: selected ? const Color(0xFF1D4ED8) : const Color(0xFF4B5563),
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
      side: BorderSide(
        color: selected ? const Color(0xFF93C5FD) : const Color(0xFFE5E7EB),
      ),
    );
  }

  Widget _replyTile(QuickReply item) {
    final isTeam = item.scope == 'team';
    return InkWell(
      onTap: () => Navigator.of(context).pop(
        QuickReplyAction(item: item, sendImmediately: false),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.title.isNotEmpty ? item.title : '未命名话术',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1F2937),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: isTeam ? const Color(0xFFEEF2FF) : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isTeam ? '团队' : '个人',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: isTeam ? const Color(0xFF4F46E5) : const Color(0xFF6B7280),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: Color(0xFF4B5563),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFFEEF4FF),
                foregroundColor: const Color(0xFF2974FF),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: const Size(52, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(context).pop(
                QuickReplyAction(item: item, sendImmediately: true),
              ),
              child: const Text('发送', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyView() {
    final hasFilter = _query.trim().isNotEmpty || _scope != 'all';
    final msg = _items.isEmpty
        ? '暂无快捷回复，可点击右上角「管理」添加个人或团队话术'
        : (_scope == 'team'
            ? '暂无团队快捷回复'
            : (_scope == 'personal' ? '暂无个人快捷回复' : '未找到匹配的快捷回复'));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.quickreply_outlined, size: 36, color: Color(0xFF9CA3AF)),
          const SizedBox(height: 10),
          Text(
            msg,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
          ),
          if (hasFilter && _items.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                _searchCtrl.clear();
                setState(() {
                  _query = '';
                  _scope = 'all';
                });
              },
              child: const Text('重置筛选'),
            ),
          ],
        ],
      ),
    );
  }
}
