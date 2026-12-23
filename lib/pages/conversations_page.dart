import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../utils/export_helper.dart';
import '../widgets/glass.dart';
import 'chat_page.dart';
import 'search_page.dart';
import 'visitor_profile_page.dart';

class ConversationsPage extends StatefulWidget {
  const ConversationsPage({super.key});

  @override
  State<ConversationsPage> createState() => _ConversationsPageState();
}

class _ConversationsPageState extends State<ConversationsPage> {
  AppState? _state;
  final ScrollController _scrollController = ScrollController();
  bool _batchMode = false;
  bool _batchBusy = false;
  final Set<String> _selectedVisitorIds = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = context.read<AppState>();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final state = _state;
    if (state == null || !state.hasMoreConvs || state.loadingMoreConvs) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      state.loadMoreConvs();
    }
  }

  void _exitBatchMode() {
    setState(() {
      _batchMode = false;
      _selectedVisitorIds.clear();
    });
  }

  void _toggleSelectVisitor(String visitorId) {
    setState(() {
      if (_selectedVisitorIds.contains(visitorId)) {
        _selectedVisitorIds.remove(visitorId);
      } else {
        _selectedVisitorIds.add(visitorId);
      }
    });
  }

  Future<void> _batchClearAwaiting(AppState state) async {
    if (_batchBusy || _selectedVisitorIds.isEmpty) return;
    setState(() => _batchBusy = true);
    try {
      final res = await state.clearVisitorsAwaitingReply(_selectedVisitorIds.toList());
      _showSnack('已消除 ${res.affected} 位客户的待回复标记');
      _exitBatchMode();
    } catch (e) {
      _showSnack('批量消除失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchClose(AppState state) async {
    if (_batchBusy || _selectedVisitorIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量关闭会话'),
        content: Text('确定关闭已选中的 ${_selectedVisitorIds.length} 位客户当前进行中的会话吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确定关闭')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _batchBusy = true);
    try {
      final res = await state.closeVisitorsConversations(_selectedVisitorIds.toList());
      _showSnack('已关闭 ${res.affected} 个会话');
      _exitBatchMode();
    } catch (e) {
      _showSnack('批量关闭失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchDelete(AppState state) async {
    if (_batchBusy || _selectedVisitorIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量删除会话'),
        content: Text('确定删除已选中的 ${_selectedVisitorIds.length} 位客户及其全部聊天记录吗？此操作不可撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _batchBusy = true);
    try {
      final res = await state.deleteVisitorsBatch(_selectedVisitorIds.toList());
      _showSnack('已删除 ${res.affected} 位客户记录');
      _exitBatchMode();
    } catch (e) {
      _showSnack('批量删除失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchExport() async {
    if (_batchBusy || _selectedVisitorIds.isEmpty) return;
    await ExportHelper.exportMultipleVisitors(
      context,
      _selectedVisitorIds.toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final convMode = state.convMode;
    final isContactedMode = convMode == 'contacted';
    final convs = isContactedMode ? state.filteredConvs : state.convs;
    final showFacetBar = state.sites.isNotEmpty ||
        state.tags.isNotEmpty ||
        state.selectedSite != null ||
        state.selectedTag != null;
    final visibleVisitorIds = convs.map((c) => c.visitorId).where((e) => e.isNotEmpty).toSet();
    final allVisibleSelected = visibleVisitorIds.isNotEmpty &&
        visibleVisitorIds.every(_selectedVisitorIds.contains);

    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        // [074] iOS 26 玻璃顶栏
        flexibleSpace: const GlassBar(border: false, child: SizedBox.expand()),
        leading: _batchMode
            ? IconButton(
                tooltip: '退出批量模式',
                icon: const Icon(Icons.close),
                onPressed: _exitBatchMode,
              )
            : null,
        title: _batchMode
            ? Text('已选 ${_selectedVisitorIds.length} 项')
            : Row(
                children: [
                  const Text('在线会话'),
                  const SizedBox(width: 8),
                  _wsBadge(state.wsAlive),
                ],
              ),
        actions: _batchMode
            ? [
                TextButton(
                  onPressed: visibleVisitorIds.isEmpty
                      ? null
                      : () {
                          setState(() {
                            if (allVisibleSelected) {
                              _selectedVisitorIds.removeAll(visibleVisitorIds);
                            } else {
                              _selectedVisitorIds.addAll(visibleVisitorIds);
                            }
                          });
                        },
                  child: Text(allVisibleSelected ? '全不选' : '全选'),
                ),
              ]
            : [
                IconButton(
                  tooltip: '全局搜索聊天记录',
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SearchPage()),
                    );
                  },
                ),
                IconButton(
                  tooltip: '批量管理',
                  icon: const Icon(Icons.checklist_rounded),
                  onPressed: () => setState(() => _batchMode = true),
                ),
                IconButton(
                  tooltip: '刷新',
                  icon: const Icon(Icons.refresh),
                  onPressed: () {
                    state.refreshConvs();
                    state.loadFacets();
                  },
                ),
              ],
        // [066] Material 3 原生 SegmentedButton，不写任何自定义样式
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment<String>(
                    value: 'all',
                    label: Text(
                      convMode == 'all' && state.convsTotal > 0
                          ? '全部 (${state.convsTotal})'
                          : '全部',
                    ),
                    icon: const Icon(Icons.list_alt),
                  ),
                  ButtonSegment<String>(
                    value: 'contacted',
                    label: Text(
                      convMode == 'contacted' && state.convsTotal > 0
                          ? '已联系 (${state.convsTotal})'
                          : '已联系',
                    ),
                    icon: const Icon(Icons.chat_bubble_outline),
                  ),
                ],
                selected: <String>{convMode},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) {
                    state.setConvFilter(mode: s.first);
                  }
                },
              ),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (_batchMode) _buildBatchActionBar(state),
          if (showFacetBar) _buildFacetBar(context, state),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await Future.wait([
                  state.refreshConvs(),
                  state.loadFacets(),
                ]);
              },
              child: convs.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        const SizedBox(height: 140),
                        const Center(
                          child: Icon(Icons.inbox_outlined, size: 64, color: Colors.grey),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: Text(
                            state.selectedSite != null || state.selectedTag != null
                                ? '当前筛选条件下暂无会话'
                                : (isContactedMode
                                    ? '暂无已联系访客（访客发首条消息后会出现）'
                                    : '暂无进行中的会话'),
                            style: const TextStyle(color: Colors.grey),
                          ),
                        ),
                        if (state.selectedSite != null || state.selectedTag != null) ...[
                          const SizedBox(height: 12),
                          Center(
                            child: TextButton.icon(
                              icon: const Icon(Icons.filter_alt_off, size: 18),
                              label: const Text('清除筛选'),
                              onPressed: () => state.setConvFilter(clearSite: true, clearTag: true),
                            ),
                          ),
                        ],
                      ],
                    )
                  : ListView.separated(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      // [074] 卡片间距 8 + 底部 96 给浮动 tab bar 让位
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                      itemCount: convs.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (ctx, i) {
                        if (i == convs.length) {
                          return _buildListFooter(state);
                        }
                        return _convTile(context, convs[i]);
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchActionBar(AppState state) {
    final hasPicked = _selectedVisitorIds.isNotEmpty && !_batchBusy;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            FilledButton.tonalIcon(
              onPressed: hasPicked ? () => _batchClearAwaiting(state) : null,
              icon: const Icon(Icons.mark_chat_read_outlined, size: 16),
              label: const Text('消除待回复', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: hasPicked ? () => _batchClose(state) : null,
              icon: const Icon(Icons.check_circle_outline, size: 16),
              label: const Text('批量关闭', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: hasPicked ? _batchExport : null,
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('批量导出', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: hasPicked ? () => _batchDelete(state) : null,
              icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
              label: const Text('批量删除', style: TextStyle(fontSize: 12, color: Colors.red)),
              style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0xFFFCA5A5))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFacetBar(BuildContext context, AppState state) {
    final hasActiveFilter = state.selectedSite != null || state.selectedTag != null;
    final selectedSite = state.selectedSite;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          if (state.sites.isNotEmpty || selectedSite != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: Icon(
                  Icons.language,
                  size: 16,
                  color: selectedSite != null ? const Color(0xFF2974FF) : Colors.grey[700],
                ),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      selectedSite ?? '全部站点',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selectedSite != null ? FontWeight.w600 : FontWeight.w500,
                        color: selectedSite != null ? const Color(0xFF2974FF) : const Color(0xFF374151),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.arrow_drop_down,
                      size: 16,
                      color: selectedSite != null ? const Color(0xFF2974FF) : Colors.grey[600],
                    ),
                  ],
                ),
                backgroundColor: selectedSite != null
                    ? const Color(0xFF2974FF).withValues(alpha: 0.12)
                    : Colors.white,
                side: BorderSide(
                  color: selectedSite != null
                      ? const Color(0xFF2974FF).withValues(alpha: 0.4)
                      : const Color(0xFFE5E7EB),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => _showSitePicker(context, state),
              ),
            ),
          for (final tf in state.tags)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text(
                  tf.count > 0 ? '${tf.tag} (${tf.count})' : tf.tag,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: state.selectedTag == tf.tag ? FontWeight.w600 : FontWeight.w400,
                    color: state.selectedTag == tf.tag
                        ? const Color(0xFF2974FF)
                        : const Color(0xFF374151),
                  ),
                ),
                selected: state.selectedTag == tf.tag,
                showCheckmark: false,
                backgroundColor: Colors.white,
                selectedColor: const Color(0xFF2974FF).withValues(alpha: 0.12),
                side: BorderSide(
                  color: state.selectedTag == tf.tag
                      ? const Color(0xFF2974FF).withValues(alpha: 0.45)
                      : const Color(0xFFE5E7EB),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: (selected) {
                  if (selected) {
                    state.setConvFilter(tag: tf.tag);
                  } else {
                    state.setConvFilter(clearTag: true);
                  }
                },
              ),
            ),
          if (hasActiveFilter)
            ActionChip(
              avatar: const Icon(Icons.close, size: 15, color: Color(0xFF6B7280)),
              label: const Text(
                '清除筛选',
                style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
              backgroundColor: const Color(0xFFF3F4F6),
              side: const BorderSide(color: Color(0xFFE5E7EB)),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onPressed: () => state.setConvFilter(clearSite: true, clearTag: true),
            ),
        ],
      ),
    );
  }

  void _showSitePicker(BuildContext context, AppState state) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final selected = state.selectedSite;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '选择站点',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.all_inclusive),
                      title: const Text('全部站点'),
                      trailing: selected == null
                          ? const Icon(Icons.check, color: Color(0xFF2974FF))
                          : null,
                      onTap: () {
                        Navigator.pop(ctx);
                        state.setConvFilter(clearSite: true);
                      },
                    ),
                    for (final sf in state.sites)
                      ListTile(
                        leading: const Icon(Icons.language),
                        title: Text(sf.site),
                        subtitle: sf.count > 0 ? Text('${sf.count} 条会话') : null,
                        trailing: selected == sf.site
                            ? const Icon(Icons.check, color: Color(0xFF2974FF))
                            : null,
                        onTap: () {
                          Navigator.pop(ctx);
                          state.setConvFilter(site: sf.site);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildListFooter(AppState state) {
    if (state.loadingMoreConvs) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (state.hasMoreConvs) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: TextButton(
            onPressed: () => state.loadMoreConvs(),
            child: const Text('加载更多'),
          ),
        ),
      );
    }
    final total = state.convsTotal > 0 ? state.convsTotal : state.convs.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          '已加载全部 $total 条会话',
          style: TextStyle(fontSize: 12, color: Colors.grey[500]),
        ),
      ),
    );
  }

  Widget _wsBadge(bool alive) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: alive ? Colors.green : Colors.red,
      ),
    );
  }

  Widget _convTile(BuildContext ctx, Conversation c) {
    final title = c.titleWithNote;
    final hasNote = c.note.trim().isNotEmpty;
    final color = _avatarColor(c.visitorId);
    final initial = (title.isNotEmpty ? title[0] : '?').toUpperCase();
    final hasUnread = c.unread > 0 || c.markedUnread;
    final badges = _buildStatusPills(c);
    final isSelected = _selectedVisitorIds.contains(c.visitorId);

    // [074] iOS 26 内容层：圆角白卡片（squircle 半径 16），玻璃只在 chrome、内容用白卡
    return Container(
      decoration: BoxDecoration(
        color: isSelected
            ? const Color(0xFFEFF6FF)
            : (c.pinned ? const Color(0xFFF8FAFF) : Colors.white),
        borderRadius: BorderRadius.circular(16),
        border: isSelected
            ? Border.all(color: const Color(0xFF2974FF), width: 1.2)
            : (c.pinned
                ? Border.all(color: const Color(0xFF2974FF).withValues(alpha: 0.18))
                : null),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (_batchMode) {
            _toggleSelectVisitor(c.visitorId);
            return;
          }
          // [051] 立刻 push 页面 + 后台拉消息（不 await），实现 IM 标准的 0ms 切换体验
          ctx.read<AppState>().openConv(c);
          Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => const ChatPage()));
        },
        onLongPress: () {
          if (_batchMode) {
            _toggleSelectVisitor(c.visitorId);
          } else {
            _showConvActions(ctx, c);
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_batchMode)
                Padding(
                  padding: const EdgeInsets.only(right: 4, top: 2),
                  child: Checkbox(
                    value: isSelected,
                    visualDensity: VisualDensity.compact,
                    onChanged: (_) => _toggleSelectVisitor(c.visitorId),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: CircleAvatar(
                  radius: 21,
                  backgroundColor: color,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (c.pinned)
                          const Padding(
                            padding: EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.push_pin,
                              size: 14,
                              color: Color(0xFF2974FF),
                            ),
                          ),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF111827),
                                  ),
                                ),
                              ),
                              if (hasNote && c.displayName != title) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    c.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey[500],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _fmt(c.updatedAt),
                          style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.displayPreview.isNotEmpty
                                ? c.displayPreview
                                : '最近活动 · ${_fmt(c.updatedAt)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[700],
                            ),
                          ),
                        ),
                        if (hasUnread) _buildUnreadBadge(c),
                      ],
                    ),
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: badges,
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.more_vert, size: 19, color: Colors.grey[500]),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: '更多操作',
                onPressed: () => _showConvActions(ctx, c),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUnreadBadge(Conversation c) {
    if (c.unread == 0 && c.markedUnread) {
      return Container(
        margin: const EdgeInsets.only(left: 8),
        width: 10,
        height: 10,
        decoration: const BoxDecoration(
          color: Colors.red,
          shape: BoxShape.circle,
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.red,
        borderRadius: BorderRadius.circular(10),
      ),
      constraints: const BoxConstraints(minWidth: 18),
      child: Text(
        c.unread > 99 ? '99+' : c.unread.toString(),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  List<Widget> _buildStatusPills(Conversation c) {
    final pills = <Widget>[];
    if (c.botState == 'pending_human') {
      pills.add(_pill('待接管', const Color(0xFFEA580C), const Color(0xFFFFEDD5)));
    } else if (c.botState == 'ai') {
      pills.add(_pill('AI', const Color(0xFF4F46E5), const Color(0xFFE0E7FF)));
    }
    if (c.awaitingReply && c.status != 'closed') {
      pills.add(_pill('待回复', const Color(0xFFB45309), const Color(0xFFFEF3C7)));
    }
    if (c.status == 'closed') {
      pills.add(_pill('已关闭', const Color(0xFF6B7280), const Color(0xFFF3F4F6)));
    }
    if (c.siteId.isNotEmpty) {
      pills.add(_pill(c.siteId, const Color(0xFF0369A1), const Color(0xFFE0F2FE)));
    }
    for (final tag in c.tags.take(2)) {
      pills.add(_pill('#$tag', const Color(0xFF374151), const Color(0xFFF3F4F6)));
    }
    return pills;
  }

  Widget _pill(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _showConvActions(BuildContext ctx, Conversation c) {
    final state = ctx.read<AppState>();
    showModalBottomSheet<void>(
      context: ctx,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.titleWithNote,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (c.siteId.isNotEmpty)
                      Text(
                        c.siteId,
                        style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(c.pinned ? Icons.push_pin_outlined : Icons.push_pin),
                title: Text(c.pinned ? '取消置顶' : '置顶会话'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  try {
                    await state.pinVisitor(c, !c.pinned);
                    _showSnack(c.pinned ? '已取消置顶' : '已置顶会话');
                  } catch (e) {
                    _showSnack('操作失败：$e');
                  }
                },
              ),
              ListTile(
                leading: Icon(c.markedUnread
                    ? Icons.mark_chat_read_outlined
                    : Icons.mark_chat_unread_outlined),
                title: Text(c.markedUnread ? '取消未读标记' : '标为未读'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  try {
                    final target = !c.markedUnread;
                    await state.setVisitorUnread(c, target);
                    _showSnack(target ? '已标为未读' : '已取消未读标记');
                  } catch (e) {
                    _showSnack('操作失败：$e');
                  }
                },
              ),
              if (!c.markedUnread && c.unread > 0)
                ListTile(
                  leading: const Icon(Icons.done_all_outlined),
                  title: const Text('标记已读'),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    try {
                      await state.setVisitorUnread(c, false);
                      _showSnack('已标记为已读');
                    } catch (e) {
                      _showSnack('操作失败：$e');
                    }
                  },
                ),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('客户画像（备注与标签）'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  Navigator.of(ctx).push(
                    MaterialPageRoute(builder: (_) => VisitorProfilePage(conv: c)),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.download_outlined, color: Color(0xFF2974FF)),
                title: const Text('导出聊天记录'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  ExportHelper.exportSingleVisitor(
                    ctx,
                    c.visitorId,
                    displayName: c.titleWithNote,
                  );
                },
              ),
              if (c.status != 'closed')
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('关闭会话'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _confirmCloseConv(ctx, state, c);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.block, color: Color(0xFFD97706)),
                title: const Text('拉黑访客'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showBlockVisitorDialog(ctx, state, c);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text('删除会话', style: TextStyle(color: Colors.red)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _confirmDeleteVisitor(ctx, state, c);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmCloseConv(BuildContext ctx, AppState state, Conversation c) {
    showDialog<void>(
      context: ctx,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('关闭会话'),
        content: Text('确定要关闭与「${c.titleWithNote}」的当前会话吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(dlgCtx);
              try {
                await state.closeConv(c);
                _showSnack('会话已关闭');
              } catch (e) {
                _showSnack('关闭失败：$e');
              }
            },
            child: const Text('确定关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _showBlockVisitorDialog(BuildContext ctx, AppState state, Conversation c) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: ctx,
      builder: (_) => _BlockVisitorDialog(conv: c),
    );
    if (result == null) return;
    final reason = result['reason']?.toString() ?? '';
    final blockIp = result['blockIp'] == true;
    try {
      await state.blockVisitor(
        c,
        blocked: true,
        reason: reason,
        blockIp: blockIp,
      );
      _showSnack(blockIp ? '已拉黑访客并封禁 IP' : '已拉黑该访客');
    } catch (e) {
      _showSnack('拉黑失败：$e');
    }
  }

  void _confirmDeleteVisitor(BuildContext ctx, AppState state, Conversation c) {
    showDialog<void>(
      context: ctx,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('确定删除「${c.titleWithNote}」及其历史会话记录吗？此操作不可撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(dlgCtx);
              try {
                await state.deleteVisitor(c);
                _showSnack('已删除会话');
              } catch (e) {
                _showSnack('删除失败：$e');
              }
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  String _fmt(DateTime t) {
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return DateFormat('HH:mm').format(t);
    }
    if (t.year == now.year) {
      return DateFormat('MM-dd HH:mm').format(t);
    }
    return DateFormat('yyyy-MM-dd').format(t);
  }

  Color _avatarColor(String id) {
    const colors = [
      Color(0xFF67C23A),
      Color(0xFFE6A23C),
      Color(0xFFF56C6C),
      Color(0xFF409EFF),
      Color(0xFF9C27B0),
      Color(0xFF00BCD4),
      Color(0xFFFF9800),
    ];
    if (id.isEmpty) return Colors.grey;
    var h = 0;
    for (final c in id.codeUnits) {
      h = ((h * 31) + c) & 0xFFFFFFFF;
    }
    return colors[h.abs() % colors.length];
  }
}

class _BlockVisitorDialog extends StatefulWidget {
  final Conversation conv;

  const _BlockVisitorDialog({required this.conv});

  @override
  State<_BlockVisitorDialog> createState() => _BlockVisitorDialogState();
}

class _BlockVisitorDialogState extends State<_BlockVisitorDialog> {
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _blockIp = false;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.conv;
    return AlertDialog(
      title: const Text('拉黑访客'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '拉黑「${c.titleWithNote}」后将无法继续发起会话。',
            style: TextStyle(fontSize: 13, color: Colors.grey[700]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonCtrl,
            decoration: const InputDecoration(
              labelText: '拉黑原因（可选）',
              hintText: '例如：恶意刷屏 / 广告骚扰',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              c.ip.isNotEmpty ? '同时封禁 IP（${c.ip}）' : '同时封禁 IP',
              style: const TextStyle(fontSize: 14),
            ),
            value: _blockIp,
            onChanged: (v) => setState(() => _blockIp = v ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
          onPressed: () => Navigator.pop(context, {
            'reason': _reasonCtrl.text.trim(),
            'blockIp': _blockIp,
          }),
          child: const Text('确认拉黑'),
        ),
      ],
    );
  }
}
