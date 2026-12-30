import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../utils/emoji_data.dart';
import '../utils/export_helper.dart';
import '../widgets/emoji_picker_sheet.dart';
import '../widgets/glass.dart';
import '../widgets/kb_from_conv_sheet.dart';
import '../widgets/message_bubble.dart';
import '../widgets/page_banner.dart';
import '../widgets/quick_reply_sheet.dart';
import 'visitor_profile_page.dart';

class ChatPage extends StatefulWidget {
  final Conversation? conv;

  const ChatPage({super.key, this.conv});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  // 用户当前是否处于「底部附近」—— 在底部时新消息自动滚到底，
  // 用户主动往上看历史时不强制滚动
  bool _autoScroll = true;
  // 缓存 AppState 引用，避免 dispose 时通过已 deactivated 的 context 查找 ancestor
  AppState? _state;
  // [041] 待发送文件队列（拍照 / 相册多选 / 文件追加，点发送时依次上传）
  final List<File> _pending = [];
  bool _sending = false;
  final _picker = ImagePicker();
  String? _draftLoadedConvId;
  int _lastMsgCount = 0;

  String? _currentConvId(AppState state) => widget.conv?.id ?? state.activeConv?.id;

  Conversation? _resolveConv(AppState state) {
    final targetId = _currentConvId(state);
    if (targetId != null && targetId.isNotEmpty) {
      return state.findConvById(targetId) ?? state.activeConv ?? widget.conv;
    }
    return state.activeConv ?? widget.conv;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final app = context.read<AppState>();
    _state = app;
    final convId = _currentConvId(app);
    if (convId != null && convId.isNotEmpty) {
      final draft = app.getDraft(convId);
      if (draft.isNotEmpty) {
        _input.text = draft;
        _input.selection = TextSelection.collapsed(offset: draft.length);
      }
      _draftLoadedConvId = convId;
    }
    if (app.quickReplies.isEmpty) {
      app.loadQuickReplies();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.read<AppState>();
    _state = app;
    final convId = _currentConvId(app);
    if (_draftLoadedConvId == null && convId != null && convId.isNotEmpty) {
      final draft = app.getDraft(convId);
      if (draft.isNotEmpty && _input.text.isEmpty) {
        _input.text = draft;
        _input.selection = TextSelection.collapsed(offset: draft.length);
      }
      _draftLoadedConvId = convId;
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _input.dispose();
    _scroll.dispose();
    if (_draftLoadedConvId != null && _state?.activeConv?.id == _draftLoadedConvId) {
      _state?.closeActive();
    }
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final state = _state;
    if (state == null) return;
    final conv = _resolveConv(state);
    if (conv == null) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent > 0 &&
        pos.pixels >= pos.maxScrollExtent - 80 &&
        state.hasMoreHistory(conv.id) &&
        !state.isLoadingMoreHistory(conv.id)) {
      state.loadOlderMessages(conv.id);
    }
  }

  /// reverse: true 模式下，pixels=0 就是视觉上的底部。
  /// 用 jumpTo(0) 而不是 maxScrollExtent，避免 ListView.builder 懒渲染时算不准的问题。
  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(0);
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// [041] 发送：先发文本（如果有），再依次上传 _pending 队列里的所有附件
  /// 任一存在就算可发；上传期间禁按发送防重复点
  Future<void> _send() async {
    if (_sending) return;
    final t = _input.text.trim();
    final files = List<File>.from(_pending);
    if (t.isEmpty && files.isEmpty) return;
    final app = context.read<AppState>();
    final conv = _resolveConv(app);
    setState(() => _sending = true);
    try {
      if (t.isNotEmpty) {
        await app.sendChat(t);
        _input.clear();
        if (conv != null) {
          app.clearDraft(conv.id);
        }
      }
      if (files.isNotEmpty) {
        // 先清 UI 防重复点；失败的不重发，用户可重新选
        setState(() => _pending.clear());
        for (final f in files) {
          final ok = await app.uploadAndSendFile(f);
          if (!ok && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('上传失败：${f.path.split(Platform.pathSeparator).last}')),
            );
          }
        }
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  Future<void> _openEmojiPicker(Conversation conv) async {
    final picked = await EmojiPickerSheet.show(context);
    if (picked == null || picked.isEmpty || !mounted) return;
    final sel = _input.selection;
    final start = sel.isValid ? sel.start : _input.text.length;
    final end = sel.isValid ? sel.end : _input.text.length;
    final res = insertEmojiAtCursor(_input.text, picked, start, end);
    _input.value = TextEditingValue(
      text: res.value,
      selection: TextSelection.collapsed(offset: res.cursor),
    );
    context.read<AppState>().setDraft(conv.id, res.value);
  }

  Future<void> _openKBFromConv(Conversation conv) async {
    final app = context.read<AppState>();
    final isAdmin = app.agent?.role == 'admin';
    final res = await KBFromConvSheet.show(
      context,
      convId: conv.id,
      isAdmin: isAdmin,
    );
    if (res == null || !mounted) return;
    _showSnack(res.summaryText);
  }

  Future<void> _openQuickReplies(Conversation conv) async {
    final app = context.read<AppState>();
    final action = await QuickReplySheet.show(
      context,
      items: app.quickReplies,
      loading: false,
      onRefresh: app.loadQuickReplies,
    );
    if (action == null || !mounted) return;
    final text = action.item.content;
    if (text.trim().isEmpty) return;
    if (action.sendImmediately) {
      await app.sendChat(text);
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      return;
    }
    final cur = _input.text;
    final next = cur.isEmpty ? text : (cur.endsWith('\n') || cur.endsWith(' ') ? '$cur$text' : '$cur $text');
    _input.text = next;
    _input.selection = TextSelection.collapsed(offset: next.length);
    app.setDraft(conv.id, next);
  }

  Future<void> _confirmRecall(Conversation conv, Message msg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤回消息'),
        content: const Text('确认撤回这条消息吗？撤回后双方将无法查看原内容。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认撤回'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final err = await context.read<AppState>().recallMessage(conv.id, msg);
    if (!mounted) return;
    _showSnack(err ?? '消息已撤回');
  }

  Future<void> _confirmRejectAi(Conversation conv, Message msg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('标记这条答得不对'),
        content: const Text('仅下架对应知识条目并标记这条回复有误（后续不再引用）。\n\n不会自动转人工，也不会改变当前 AI / 人工接待状态。如需人工处理，请自行点击「接管」回复访客，或由访客自己点击「转人工客服」按钮。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('下架并标记'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final err = await context.read<AppState>().rejectAiReply(conv.id, msg);
    if (!mounted) return;
    _showSnack(err ?? '已标记答错并下架知识（会话接待状态未改变）');
  }

  Future<void> _handleMoreAction(Conversation conv, String action) async {
    final app = context.read<AppState>();
    if (action == 'pin') {
      final target = !(conv.pinned || conv.pinnedAt != null);
      try {
        await app.pinVisitor(conv, target);
        _showSnack(target ? '已置顶会话' : '已取消置顶');
      } catch (e) {
        _showSnack('操作失败：$e');
      }
      return;
    }
    if (action == 'unread') {
      final target = !conv.markedUnread;
      try {
        await app.setVisitorUnread(conv, target);
        _showSnack(target ? '已标为未读' : '已取消未读标记');
      } catch (e) {
        _showSnack('操作失败：$e');
      }
      return;
    }
    if (action == 'kb') {
      await _openKBFromConv(conv);
      return;
    }
    if (action == 'export') {
      await ExportHelper.exportSingleVisitor(
        context,
        conv.visitorId,
        displayName: conv.titleWithNote,
      );
      return;
    }
    if (action == 'close') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('关闭会话'),
          content: Text('确认关闭与「${conv.titleWithNote}」的当前会话吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认关闭'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await app.closeConv(conv);
        _showSnack('会话已关闭');
      } catch (e) {
        _showSnack('关闭会话失败：$e');
      }
      return;
    }
    if (action == 'block') {
      final res = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _ChatBlockVisitorDialog(conv: conv),
      );
      if (res == null || !mounted) return;
      try {
        await app.blockVisitor(
          conv,
          blocked: true,
          reason: res['reason']?.toString() ?? '',
          blockIp: res['blockIp'] == true,
        );
        _showSnack('已拉黑访客');
      } catch (e) {
        _showSnack('拉黑失败：$e');
      }
    }
  }

  /// [041] 弹底部菜单：拍照 / 相册多选 / 任意文件
  Future<void> _pickAttachment() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选（可多选）'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: const Text('选择文件'),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'camera') {
        final x = await _picker.pickImage(source: ImageSource.camera, imageQuality: 88);
        if (!mounted) return;
        if (x != null) setState(() => _pending.add(File(x.path)));
      } else if (action == 'gallery') {
        final xs = await _picker.pickMultiImage(imageQuality: 88);
        if (!mounted) return;
        if (xs.isNotEmpty) {
          setState(() => _pending.addAll(xs.map((x) => File(x.path))));
        }
      } else if (action == 'file') {
        final files = await FilePicker.pickFiles();
        if (!mounted) return;
        if (files.isNotEmpty) {
          final picked = files.where((f) => f.path != null).map((f) => File(f.path!));
          setState(() => _pending.addAll(picked));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('选择失败：$e')));
      }
    }
  }

  void _removePending(File f) {
    setState(() => _pending.remove(f));
  }

  Widget _buildAppBarSubtitle(AppState state, Conversation conv) {
    String text;
    Color color;
    if (state.isVisitorTyping(conv.id)) {
      text = '对方正在输入…';
      color = const Color(0xFF059669);
    } else if (conv.botState == 'ai') {
      text = 'AI 接待中';
      color = const Color(0xFF6366F1);
    } else if (conv.botState == 'pending_human') {
      text = '待人工接管';
      color = const Color(0xFFEA580C);
    } else if (conv.status == 'closed') {
      text = '会话已关闭';
      color = const Color(0xFF6B7280);
    } else if (conv.location.isNotEmpty) {
      text = conv.location;
      color = const Color(0xFF6B7280);
    } else {
      text = conv.displayName;
      color = const Color(0xFF6B7280);
    }
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: color),
    );
  }

  Widget _buildHistoryIndicator(AppState state, Conversation conv, bool hasMsgs) {
    if (state.isLoadingMoreHistory(conv.id)) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (!state.hasMoreHistory(conv.id) && hasMsgs) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: Text(
            '已显示全部历史消息',
            style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildAiHandoffBanner(Message m) {
    final text = m.content.isNotEmpty ? m.content : '会话已转入人工接待';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF3C7),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFCD34D)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.support_agent, size: 16, color: Color(0xFFB45309)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF92400E),
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final conv = _resolveConv(state);
    if (conv == null) {
      return const Scaffold(body: Center(child: Text('未选中会话')));
    }
    final msgs = state.messages;
    final lastMine = _lastMineMsg(msgs, state.agent?.id ?? -1);
    final isPinned = conv.pinned || conv.pinnedAt != null;
    // 仅当有新消息追加且用户当前在底部附近时，自动跟随到底；避免无关状态广播拉回历史阅读位置
    final hasNewMsgs = msgs.length > _lastMsgCount;
    _lastMsgCount = msgs.length;
    if (hasNewMsgs && _autoScroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _autoScroll) _scrollToBottom();
      });
    }

    // [074] iOS 26 官方风格：浅色内容层（系统灰 #F2F2F7），玻璃只用在顶栏/输入栏（chrome）。
    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        // [074] 玻璃顶栏：GlassBar 充满 AppBar 区域（含状态栏），标题/返回浮在上面
        flexibleSpace: const GlassBar(border: false, child: SizedBox.expand()),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20, color: Color(0xFF1C1C1E)),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              conv.titleWithNote,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1C1C1E),
              ),
            ),
            const SizedBox(height: 1),
            _buildAppBarSubtitle(state, conv),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '客户画像',
            icon: const Icon(Icons.person_outline, color: Color(0xFF1C1C1E)),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => VisitorProfilePage(conv: conv)),
              );
            },
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz, color: Color(0xFF1C1C1E)),
            onSelected: (v) => _handleMoreAction(conv, v),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'pin',
                child: Row(
                  children: [
                    Icon(isPinned ? Icons.push_pin_outlined : Icons.push_pin, size: 18),
                    const SizedBox(width: 8),
                    Text(isPinned ? '取消置顶' : '置顶会话'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'unread',
                child: Row(
                  children: [
                    Icon(
                      conv.markedUnread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(conv.markedUnread ? '取消未读' : '标为未读'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'kb',
                child: Row(
                  children: [
                    Icon(Icons.auto_stories_outlined, size: 18, color: Color(0xFF059669)),
                    SizedBox(width: 8),
                    Text('存入 AI 知识库'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'export',
                child: Row(
                  children: [
                    Icon(Icons.download_outlined, size: 18, color: Color(0xFF2974FF)),
                    SizedBox(width: 8),
                    Text('导出聊天记录'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'close',
                child: Row(
                  children: [
                    Icon(Icons.check_circle_outline, size: 18),
                    SizedBox(width: 8),
                    Text('关闭会话'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'block',
                child: Row(
                  children: [
                    Icon(Icons.block_outlined, size: 18, color: Color(0xFFDC2626)),
                    SizedBox(width: 8),
                    Text('拉黑访客', style: TextStyle(color: Color(0xFFDC2626))),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (state.isReadOnlyConv(conv.id))
            Container(
              width: double.infinity,
              color: const Color(0xFFFEF3C7),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.visibility_outlined, size: 16, color: Color(0xFFB45309)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${state.readOnlyOwnerOf(conv.id)} 正在接待此会话，当前为只读模式',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // [037] 访客来源 / 当前页 / 位置信息条（对齐 admin web Console.vue 的访客信息）
          // AppBar 顶部容易被截断看不清，单独放到正文顶部，每条独立一行 + 自动换行，URL 再长也能看清
          _visitorInfoBar(conv),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
                  // reverse: true 模式下，pixels=0 就是底部，pixels 增大时往历史方向走
                  _autoScroll = n.metrics.pixels < 50;
                }
                return false;
              },
              // reverse: true —— 进入页面时天然显示最新消息（在视觉底部），
              // 不再依赖 maxScrollExtent 计算，告别 ListView 懒渲染滚不到底的坑
              // [051] 加 loading 态：openConv 立刻 push 页面后，messages 暂时空，显示 spinner
              //       而不是空白页；HTTP 拉到消息后 notifyListeners 自动重渲染
              child: (msgs.isEmpty && state.loadingMessages)
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 32, height: 32,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          SizedBox(height: 12),
                          Text('加载消息中…', style: TextStyle(color: Colors.grey, fontSize: 13)),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.only(top: 12, bottom: 8),
                      itemCount: msgs.length + 1,
                      itemBuilder: (ctx, i) {
                        if (i == msgs.length) {
                          return _buildHistoryIndicator(state, conv, msgs.isNotEmpty);
                        }
                        // i 是从底往上的 index；映射到原数组的真实索引
                        final realIdx = msgs.length - 1 - i;
                        final m = msgs[realIdx];
                        final prev = realIdx == 0 ? null : msgs[realIdx - 1];
                        return _row(conv, m, prev, lastMine, state);
                      },
                    ),
            ),
          ),
          _inputBar(conv, readOnlyOwner: state.readOnlyOwnerOf(conv.id)),
        ],
      ),
    );
  }

  /// 访客信息条：来源 / 当前页 / 地理位置，对齐 admin Console.vue 的访客信息块
  /// 三项任一非空才显示；URL 太长支持换行而不是 ellipsis（爷爷反馈"看不清"）
  Widget _visitorInfoBar(Conversation conv) {
    final rows = <Widget>[];
    if (conv.referer.isNotEmpty) {
      rows.add(_infoLine('来源', conv.referer));
    }
    if (conv.lastPage.isNotEmpty) {
      rows.add(_infoLine('当前页', conv.lastPage));
    }
    if (conv.location.isNotEmpty) {
      rows.add(_infoLine('位置', conv.location));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: const Color(0xFFF5F7FA),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _infoLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 13, color: Color(0xFF606266), height: 1.4),
          children: [
            TextSpan(
              text: '$label：',
              style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF303133)),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }

  Widget _row(Conversation conv, Message m, Message? prev, Message? lastMine, AppState state) {
    final myId = state.agent?.id.toString() ?? '';
    final isMine = m.sender == 'agent' && m.senderRef == myId;
    final isLastMine = isMine && lastMine != null && lastMine.id == m.id && !m.recalled;
    final showRead = isLastMine && lastMine.read;

    final children = <Widget>[];
    if (prev == null || m.createdAt.difference(prev.createdAt).inMinutes >= 5) {
      children.add(TimeDivider(ts: m.createdAt));
    }
    if (prev != null && prev.convId.isNotEmpty && m.convId.isNotEmpty && prev.convId != m.convId) {
      children.add(_buildSessionDivider());
    }
    if (m.isPageNavigation) {
      children.add(PageBanner(msg: m));
    } else if (m.isAiHandoff) {
      children.add(_buildAiHandoffBanner(m));
    } else {
      children.add(MessageBubble(
        msg: m,
        isMine: isMine,
        showRead: showRead,
        showDeliveryStatus: isLastMine || m.sendStatus == 'failed',
        backendUrl: state.backendUrl ?? '',
        token: state.token,
        onRetry: isMine && m.sendStatus == 'failed'
            ? () => state.retrySendMessage(m.convId, m)
            : null,
        onRecall: m.canRecall ? () => _confirmRecall(conv, m) : null,
        onRejectAi: m.isAi && !m.aiRejected ? () => _confirmRejectAi(conv, m) : null,
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _buildSessionDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Row(
        children: [
          const Expanded(child: Divider(color: Color(0xFFD1D5DB))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '新会话段',
              style: TextStyle(fontSize: 11, color: Colors.grey[500]),
            ),
          ),
          const Expanded(child: Divider(color: Color(0xFFD1D5DB))),
        ],
      ),
    );
  }

  Message? _lastMineMsg(List<Message> list, int myId) {
    final s = myId.toString();
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i];
      if (m.sender == 'agent' && m.senderRef == s) return m;
    }
    return null;
  }

  Widget _inputBar(Conversation conv, {String? readOnlyOwner}) {
    final readOnly = readOnlyOwner != null && readOnlyOwner.isNotEmpty;
    // [074] 输入栏玻璃化（iOS26 chrome 层）：克制毛玻璃 + 发丝边，浮在浅色内容上
    return GlassBar(
      padding: EdgeInsets.only(
        left: 6, right: 10, top: 10,
        bottom: 10 + MediaQuery.of(context).padding.bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_pending.isNotEmpty) _pendingBar(),
            Row(
              children: [
                IconButton(
                  tooltip: '添加图片 / 文件',
                  onPressed: (_sending || readOnly) ? null : _pickAttachment,
                  icon: const Icon(Icons.add_circle_outline, size: 25, color: Color(0xFF2974FF)),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                ),
                IconButton(
                  tooltip: '表情',
                  onPressed: (_sending || readOnly) ? null : () => _openEmojiPicker(conv),
                  icon: const Icon(Icons.emoji_emotions_outlined, size: 24, color: Color(0xFF2974FF)),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                ),
                IconButton(
                  tooltip: '快捷回复',
                  onPressed: (_sending || readOnly) ? null : () => _openQuickReplies(conv),
                  icon: const Icon(Icons.bolt_outlined, size: 24, color: Color(0xFF2974FF)),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !readOnly,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onChanged: (text) {
                      final app = context.read<AppState>();
                      app.setDraft(conv.id, text);
                      if (text.trim().isNotEmpty) {
                        app.sendTyping(conv.id);
                      }
                    },
                    onSubmitted: (_) => readOnly ? null : _send(),
                    decoration: InputDecoration(
                      hintText: readOnly ? '$readOnlyOwner 接待中（只读）' : '输入消息',
                      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  onPressed: (_sending || readOnly) ? null : _send,
                  child: _sending
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('发送'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// [041] 待发送文件 chip 队列：缩略图（图片）/ 文件图标，长按或 × 移除
  Widget _pendingBar() {
    return Container(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 6, runSpacing: 6,
        children: _pending.map(_pendingChip).toList(),
      ),
    );
  }

  Widget _pendingChip(File f) {
    final name = f.path.split(Platform.pathSeparator).last;
    final lname = name.toLowerCase();
    final isImage = lname.endsWith('.jpg') || lname.endsWith('.jpeg') ||
        lname.endsWith('.png') || lname.endsWith('.gif') ||
        lname.endsWith('.webp') || lname.endsWith('.heic');
    return Container(
      constraints: const BoxConstraints(maxWidth: 200),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isImage)
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.file(f, width: 36, height: 36, fit: BoxFit.cover),
            )
          else
            Container(
              width: 30, height: 30,
              decoration: BoxDecoration(
                color: const Color(0xFFEEF4FF),
                borderRadius: BorderRadius.circular(5),
              ),
              child: const Icon(Icons.insert_drive_file_outlined, size: 18, color: Color(0xFF2974FF)),
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              name,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF2C3034)),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => _removePending(f),
            borderRadius: BorderRadius.circular(10),
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.close, size: 16, color: Color(0xFF9CA3AF)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatBlockVisitorDialog extends StatefulWidget {
  final Conversation conv;

  const _ChatBlockVisitorDialog({required this.conv});

  @override
  State<_ChatBlockVisitorDialog> createState() => _ChatBlockVisitorDialogState();
}

class _ChatBlockVisitorDialogState extends State<_ChatBlockVisitorDialog> {
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _blockIp = false;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final conv = widget.conv;
    return AlertDialog(
      title: const Text('拉黑访客'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '拉黑「${conv.titleWithNote}」后将拦截其后续消息并关闭当前会话。',
            style: TextStyle(fontSize: 13, color: Colors.grey[700]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonCtrl,
            maxLines: 2,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: '拉黑原因（可选）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _blockIp,
            onChanged: (v) => setState(() => _blockIp = v ?? false),
            title: Text(
              conv.ip.isNotEmpty ? '同时封禁 IP（${conv.ip}）' : '同时封禁 IP',
              style: const TextStyle(fontSize: 13),
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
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
