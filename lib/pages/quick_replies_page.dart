import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../widgets/glass.dart';

/// 快捷回复管理页：支持个人话术增删改，管理员额外支持团队话术增删改。
/// 对齐 Web 端 /api/agent/quick-replies CRUD 契约。
class QuickRepliesPage extends StatefulWidget {
  const QuickRepliesPage({super.key});

  @override
  State<QuickRepliesPage> createState() => _QuickRepliesPageState();
}

class _QuickRepliesPageState extends State<QuickRepliesPage> {
  String _scope = 'all'; // 'all' | 'team' | 'personal'
  String _query = '';
  final _searchCtrl = TextEditingController();
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await context.read<AppState>().loadQuickReplies();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openEditor({QuickReply? editing}) async {
    final state = context.read<AppState>();
    final isAdmin = state.agent?.role == 'admin';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _QuickReplyEditDialog(
        editing: editing,
        isAdmin: isAdmin,
        defaultScope: _scope == 'team' && isAdmin ? 'team' : 'personal',
      ),
    );
    if (result == null || !mounted) return;
    final title = result['title']?.toString() ?? '';
    final content = result['content']?.toString() ?? '';
    final scope = result['scope']?.toString() ?? 'personal';
    final sortOrder = result['sortOrder'] is int ? result['sortOrder'] as int : 0;

    final String? err;
    if (editing == null) {
      err = await state.createQuickReply(
        scope: scope,
        title: title,
        content: content,
        sortOrder: sortOrder,
      );
    } else {
      err = await state.updateQuickReply(
        editing.id,
        title: title,
        content: content,
        sortOrder: sortOrder,
      );
    }
    if (!mounted) return;
    _showSnack(err ?? (editing == null ? '快捷回复已添加' : '快捷回复已更新'));
  }

  Future<void> _confirmDelete(QuickReply item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除快捷回复'),
        content: Text('确认删除「${item.title.isNotEmpty ? item.title : '该条话术'}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final err = await context.read<AppState>().deleteQuickReply(item.id);
    if (!mounted) return;
    _showSnack(err ?? '已删除');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isAdmin = state.agent?.role == 'admin';
    final all = state.quickReplies;
    final q = _query.trim().toLowerCase();
    final filtered = all.where((item) {
      if (_scope != 'all' && item.scope != _scope) return false;
      if (q.isEmpty) return true;
      return item.title.toLowerCase().contains(q) || item.content.toLowerCase().contains(q);
    }).toList(growable: false);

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
          '快捷回复管理',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF1C1C1E)),
        ),
        actions: [
          IconButton(
            tooltip: '新建话术',
            icon: const Icon(Icons.add, color: Color(0xFF2974FF)),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('新建话术'),
      ),
      body: Column(
        children: [
          if (_refreshing) const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索标题或话术内容…',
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
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                _chip('all', '全部', all.length),
                const SizedBox(width: 8),
                _chip('team', '团队', all.where((e) => e.scope == 'team').length),
                const SizedBox(width: 8),
                _chip('personal', '个人', all.where((e) => e.scope == 'personal').length),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: filtered.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(height: 120),
                        Center(child: Icon(Icons.quickreply_outlined, size: 52, color: Color(0xFF9CA3AF))),
                        SizedBox(height: 10),
                        Center(
                          child: Text(
                            '暂无快捷回复，点击右下角「新建话术」添加',
                            style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final item = filtered[i];
                        final isTeam = item.scope == 'team';
                        final canEdit = !isTeam || isAdmin;
                        return Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: isTeam
                                                ? const Color(0xFFEEF2FF)
                                                : const Color(0xFFF3F4F6),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            isTeam ? '团队' : '个人',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: isTeam
                                                  ? const Color(0xFF4F46E5)
                                                  : const Color(0xFF6B7280),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      item.content,
                                      maxLines: 3,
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
                              if (canEdit) ...[
                                IconButton(
                                  tooltip: '编辑',
                                  icon: const Icon(Icons.edit_outlined, size: 19, color: Color(0xFF2974FF)),
                                  onPressed: () => _openEditor(editing: item),
                                ),
                                IconButton(
                                  tooltip: '删除',
                                  icon: const Icon(Icons.delete_outline, size: 19, color: Color(0xFFDC2626)),
                                  onPressed: () => _confirmDelete(item),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String value, String label, int count) {
    final selected = _scope == value;
    return ChoiceChip(
      label: Text('$label ($count)', style: const TextStyle(fontSize: 12)),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      selectedColor: const Color(0xFFE0ECFF),
      onSelected: (_) => setState(() => _scope = value),
    );
  }
}

class _QuickReplyEditDialog extends StatefulWidget {
  final QuickReply? editing;
  final bool isAdmin;
  final String defaultScope;

  const _QuickReplyEditDialog({
    required this.editing,
    required this.isAdmin,
    required this.defaultScope,
  });

  @override
  State<_QuickReplyEditDialog> createState() => _QuickReplyEditDialogState();
}

class _QuickReplyEditDialogState extends State<_QuickReplyEditDialog> {
  late String _scope;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  late final TextEditingController _sortCtrl;
  String? _err;

  @override
  void initState() {
    super.initState();
    _scope = widget.editing?.scope ?? widget.defaultScope;
    _titleCtrl = TextEditingController(text: widget.editing?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.editing?.content ?? '');
    _sortCtrl = TextEditingController(text: '${widget.editing?.sortOrder ?? 0}');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _sortCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (title.runes.length > 32) {
      setState(() => _err = '标题最多 32 字');
      return;
    }
    if (content.isEmpty || content.runes.length > 1000) {
      setState(() => _err = '内容长度需为 1~1000 字');
      return;
    }
    final sortOrder = int.tryParse(_sortCtrl.text.trim()) ?? 0;
    Navigator.of(context).pop({
      'scope': _scope,
      'title': title,
      'content': content,
      'sortOrder': sortOrder,
    });
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.editing != null;
    return AlertDialog(
      title: Text(isEdit ? '编辑快捷回复' : '新建快捷回复'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isEdit && widget.isAdmin) ...[
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(value: 'personal', label: Text('个人话术')),
                  ButtonSegment<String>(value: 'team', label: Text('团队话术')),
                ],
                selected: <String>{_scope},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) setState(() => _scope = s.first);
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _titleCtrl,
              maxLength: 32,
              decoration: const InputDecoration(
                labelText: '标题（可选，最多 32 字）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _contentCtrl,
              maxLength: 1000,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: '回复内容（1~1000 字）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sortCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '排序权重（越小越靠前）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: Text(isEdit ? '保存' : '添加')),
      ],
    );
  }
}
