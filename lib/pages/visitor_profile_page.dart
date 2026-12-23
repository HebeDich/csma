import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../utils/export_helper.dart';
import '../widgets/glass.dart';
import 'chat_page.dart';

class VisitorProfilePage extends StatefulWidget {
  final Conversation conv;

  const VisitorProfilePage({super.key, required this.conv});

  @override
  State<VisitorProfilePage> createState() => _VisitorProfilePageState();
}

class _VisitorProfilePageState extends State<VisitorProfilePage> {
  static const int _maxNoteLength = 500;
  static const int _maxTagCount = 10;
  static const int _maxTagLength = 16;

  late final TextEditingController _noteCtrl;
  final TextEditingController _tagCtrl = TextEditingController();
  late List<String> _tags;

  bool _loading = true;
  bool _profileLoaded = false;
  String? _loadError;
  bool _saving = false;
  bool _updatingQuickAction = false;

  bool _pinned = false;
  bool _markedUnread = false;
  bool _blocked = false;
  String _blockReason = '';
  bool _ipBlocked = false;
  bool _loadingRelated = false;
  List<RelatedVisitor> _relatedVisitors = const [];

  @override
  void initState() {
    super.initState();
    _noteCtrl = TextEditingController(text: widget.conv.note);
    _tags = List<String>.from(widget.conv.tags);
    _pinned = widget.conv.pinned || widget.conv.pinnedAt != null;
    _markedUnread = widget.conv.markedUnread;
    _loadProfile();
    _loadRelatedVisitors();
  }

  Future<void> _loadRelatedVisitors() async {
    setState(() => _loadingRelated = true);
    try {
      final list = await Api.listRelatedVisitors(widget.conv.visitorId);
      if (!mounted) return;
      setState(() {
        _relatedVisitors = list;
        _loadingRelated = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRelated = false);
    }
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    _tagCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    if (mounted && (!_loading || _loadError != null)) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    final state = context.read<AppState>();
    if (state.tags.isEmpty) {
      state.loadFacets();
    }
    final profile = await state.loadVisitorProfile(widget.conv.visitorId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (profile != null) {
        _profileLoaded = true;
        _loadError = null;
        _noteCtrl.text = profile.note;
        _tags = List<String>.from(profile.tags);
        _pinned = profile.pinned;
        _markedUnread = profile.markedUnread;
        _blocked = profile.blocked;
        _blockReason = profile.blockReason;
        _ipBlocked = profile.ipBlocked;
      } else {
        _loadError = '加载客户资料失败，当前仅展示缓存信息';
      }
    });
  }

  Conversation _latestConv(AppState state) {
    return state.findConvById(widget.conv.id) ?? widget.conv;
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

  void _copyText(String label, String value) {
    if (value.isEmpty) return;
    Clipboard.setData(ClipboardData(text: value));
    _showSnack('已复制$label');
  }

  void _addTag([String? preset]) {
    final raw = (preset ?? _tagCtrl.text).trim();
    if (raw.isEmpty) {
      _showSnack('标签不能为空');
      return;
    }
    if (raw.runes.length > _maxTagLength) {
      _showSnack('标签长度需为 1~$_maxTagLength 字');
      return;
    }
    if (_tags.contains(raw)) {
      _showSnack('标签「$raw」已存在');
      if (preset == null) _tagCtrl.clear();
      return;
    }
    if (_tags.length >= _maxTagCount) {
      _showSnack('最多添加 $_maxTagCount 个标签');
      return;
    }
    setState(() {
      _tags.add(raw);
      if (preset == null) _tagCtrl.clear();
    });
  }

  void _removeTag(String tag) {
    setState(() => _tags.remove(tag));
  }

  Future<void> _saveProfile() async {
    if (_saving) return;
    final note = _noteCtrl.text.trim();
    if (note.runes.length > _maxNoteLength) {
      _showSnack('备注最多 $_maxNoteLength 字');
      return;
    }
    setState(() => _saving = true);
    final err = await context.read<AppState>().saveVisitorProfile(
          widget.conv.visitorId,
          note: note,
          tags: List<String>.from(_tags),
        );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      _showSnack(err);
    } else {
      _showSnack('客户资料已保存');
      context.read<AppState>().loadFacets();
    }
  }

  Future<void> _togglePin(Conversation conv, bool value) async {
    if (_updatingQuickAction) return;
    setState(() {
      _updatingQuickAction = true;
      _pinned = value;
    });
    try {
      await context.read<AppState>().pinVisitor(conv, value);
      _showSnack(value ? '已置顶会话' : '已取消置顶');
    } catch (e) {
      if (mounted) {
        setState(() => _pinned = !value);
        _showSnack('操作失败：$e');
      }
    } finally {
      if (mounted) setState(() => _updatingQuickAction = false);
    }
  }

  Future<void> _toggleUnread(Conversation conv, bool value) async {
    if (_updatingQuickAction) return;
    setState(() {
      _updatingQuickAction = true;
      _markedUnread = value;
    });
    try {
      await context.read<AppState>().setVisitorUnread(conv, value);
      _showSnack(value ? '已标为未读' : '已取消未读标记');
    } catch (e) {
      if (mounted) {
        setState(() => _markedUnread = !value);
        _showSnack('操作失败：$e');
      }
    } finally {
      if (mounted) setState(() => _updatingQuickAction = false);
    }
  }

  Future<void> _handleBlockAction(Conversation conv) async {
    if (_updatingQuickAction) return;
    if (_blocked) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('解除拉黑'),
          content: Text('确认解除对「${conv.titleWithNote}」的拉黑吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认解除'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      setState(() => _updatingQuickAction = true);
      try {
        await context.read<AppState>().blockVisitor(
              conv,
              blocked: false,
              reason: '',
              blockIp: false,
            );
        if (!mounted) return;
        setState(() {
          _blocked = false;
          _blockReason = '';
          _ipBlocked = false;
        });
        _showSnack('已解除拉黑');
      } catch (e) {
        _showSnack('解除拉黑失败：$e');
      } finally {
        if (mounted) setState(() => _updatingQuickAction = false);
      }
      return;
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ProfileBlockDialog(
        conv: conv,
        initialReason: _blockReason,
      ),
    );
    if (result == null || !mounted) return;

    final reason = result['reason']?.toString() ?? '';
    final shouldBlockIp = result['blockIp'] == true;
    setState(() => _updatingQuickAction = true);
    try {
      await context.read<AppState>().blockVisitor(
            conv,
            blocked: true,
            reason: reason,
            blockIp: shouldBlockIp,
          );
      if (!mounted) return;
      setState(() {
        _blocked = true;
        _blockReason = reason;
        _ipBlocked = shouldBlockIp;
      });
      _showSnack('已拉黑访客');
    } catch (e) {
      _showSnack('拉黑失败：$e');
    } finally {
      if (mounted) setState(() => _updatingQuickAction = false);
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'closed':
        return '已关闭';
      case 'open':
      case '':
        return '进行中';
      default:
        return status;
    }
  }

  String _botStateLabel(String botState) {
    switch (botState) {
      case 'ai':
        return 'AI 接待中';
      case 'pending_human':
        return '待人工接管';
      case 'human':
        return '人工接待';
      case 'off':
      case '':
      default:
        return '未开启 AI';
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final conv = _latestConv(state);
    final suggestedTags = state.tags
        .map((t) => t.tag)
        .where((t) => t.isNotEmpty && !_tags.contains(t))
        .take(12)
        .toList(growable: false);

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
          '客户画像',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF1C1C1E)),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _saveProfile,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    '保存',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_loadError != null && !_loading)
            Container(
              width: double.infinity,
              color: const Color(0xFFFFFBEB),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 18, color: Color(0xFFD97706)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _loadError!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF92400E)),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _loadProfile,
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
              children: [
                _buildBasicInfoCard(conv),
                const SizedBox(height: 12),
                _buildNoteCard(),
                const SizedBox(height: 12),
                _buildTagsCard(suggestedTags),
                const SizedBox(height: 12),
                _buildRelatedVisitorsCard(),
                const SizedBox(height: 12),
                _buildQuickManageCard(conv),
                const SizedBox(height: 16),
                SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _saveProfile,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.save_outlined, size: 18),
                    label: Text(_saving ? '保存中…' : '保存客户资料'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({required String title, IconData? icon, Widget? trailing, required Widget child}) {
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
              if (icon != null) ...[
                Icon(icon, size: 18, color: const Color(0xFF2974FF)),
                const SizedBox(width: 6),
              ],
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1C1C1E),
                ),
              ),
              const Spacer(),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildBasicInfoCard(Conversation conv) {
    return _card(
      title: '基础信息',
      icon: Icons.badge_outlined,
      child: Column(
        children: [
          _infoRow('访客标识', conv.displayName),
          _infoRow(
            '访客 ID',
            conv.visitorId,
            copyable: true,
            onCopy: () => _copyText('访客 ID', conv.visitorId),
          ),
          _infoRow('站点', conv.siteId.isNotEmpty ? conv.siteId : '未标注'),
          _infoRow('地区', conv.location.isNotEmpty ? conv.location : '未知'),
          _infoRow(
            'IP 地址',
            conv.ip.isNotEmpty ? conv.ip : '未知',
            copyable: conv.ip.isNotEmpty,
            onCopy: conv.ip.isNotEmpty ? () => _copyText('IP', conv.ip) : null,
          ),
          _infoRow('来源页面', conv.referer.isNotEmpty ? conv.referer : '直接访问'),
          _infoRow('当前页面', conv.lastPage.isNotEmpty ? conv.lastPage : '暂无'),
          _infoRow(
            '会话 / AI 状态',
            '${_statusLabel(conv.status)} · ${_botStateLabel(conv.botState)}',
            isLast: true,
          ),
        ],
      ),
    );
  }

  Widget _infoRow(
    String label,
    String value, {
    bool copyable = false,
    VoidCallback? onCopy,
    bool isLast = false,
  }) {
    final row = Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, color: Color(0xFF1F2937), height: 1.4),
            ),
          ),
          if (copyable)
            const Padding(
              padding: EdgeInsets.only(left: 6, top: 2),
              child: Icon(Icons.copy_outlined, size: 15, color: Color(0xFF2974FF)),
            ),
        ],
      ),
    );
    if (!copyable || onCopy == null) return row;
    return InkWell(
      onTap: onCopy,
      borderRadius: BorderRadius.circular(6),
      child: row,
    );
  }

  Widget _buildNoteCard() {
    return _card(
      title: '客户备注',
      icon: Icons.edit_note_outlined,
      child: TextField(
        controller: _noteCtrl,
        minLines: 3,
        maxLines: 6,
        maxLength: _maxNoteLength,
        decoration: InputDecoration(
          hintText: '填写客户姓名、意向产品、跟进记录等备注信息…',
          filled: true,
          fillColor: const Color(0xFFF9FAFB),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
        ),
      ),
    );
  }

  Widget _buildTagsCard(List<String> suggestedTags) {
    return _card(
      title: '客户标签',
      icon: Icons.sell_outlined,
      trailing: Text(
        '${_tags.length}/$_maxTagCount',
        style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_tags.isEmpty)
            const Text(
              '暂无标签，可在下方输入并添加',
              style: TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _tags
                  .map(
                    (tag) => InputChip(
                      label: Text(tag, style: const TextStyle(fontSize: 12)),
                      onDeleted: () => _removeTag(tag),
                      deleteIconColor: const Color(0xFF6B7280),
                      backgroundColor: const Color(0xFFEEF4FF),
                      side: const BorderSide(color: Color(0xFFBFDBFE)),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(growable: false),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _tagCtrl,
                  maxLength: _maxTagLength,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addTag(),
                  decoration: InputDecoration(
                    hintText: '输入新标签（1~$_maxTagLength 字）',
                    counterText: '',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF9FAFB),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _tags.length >= _maxTagCount ? null : () => _addTag(),
                child: const Text('添加'),
              ),
            ],
          ),
          if (suggestedTags.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '常用标签推荐（点击添加）',
              style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: suggestedTags
                  .map(
                    (tag) => ActionChip(
                      label: Text('+ $tag', style: const TextStyle(fontSize: 12)),
                      onPressed: _tags.length >= _maxTagCount ? null : () => _addTag(tag),
                      visualDensity: VisualDensity.compact,
                      backgroundColor: const Color(0xFFF3F4F6),
                      side: const BorderSide(color: Color(0xFFE5E7EB)),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRelatedVisitorsCard() {
    return _card(
      title: '同 IP / 指纹关联访客',
      icon: Icons.hub_outlined,
      trailing: _loadingRelated
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              '${_relatedVisitors.length} 位',
              style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
            ),
      child: _relatedVisitors.isEmpty
          ? Text(
              _loadingRelated ? '正在查询关联记录…' : '暂无同 IP 或同设备指纹的关联访客',
              style: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
            )
          : Column(
              children: [
                for (var i = 0; i < _relatedVisitors.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _relatedTile(_relatedVisitors[i]),
                ],
              ],
            ),
    );
  }

  Widget _relatedTile(RelatedVisitor item) {
    final lastTime = item.lastSeenAt != null
        ? DateFormat('MM-dd HH:mm').format(item.lastSeenAt!)
        : '';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Row(
        children: [
          Flexible(
            child: Text(
              item.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF4FF),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              item.reasonLabel,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2974FF),
              ),
            ),
          ),
          if (item.blocked) ...[
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                '已拉黑',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFFDC2626)),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        [
          if (item.siteId.isNotEmpty) item.siteId,
          if (item.ip.isNotEmpty) item.ip,
          if (lastTime.isNotEmpty) '最近 $lastTime',
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
      ),
      trailing: item.convId.isNotEmpty
          ? const Icon(Icons.chevron_right, size: 18, color: Color(0xFF9CA3AF))
          : null,
      onTap: item.convId.isEmpty
          ? null
          : () {
              final app = context.read<AppState>();
              final target = app.findConvById(item.convId) ??
                  app.findConvByVisitorId(item.visitorId) ??
                  Conversation(
                    id: item.convId,
                    visitorId: item.visitorId,
                    identifier: item.identifier,
                    note: item.note,
                    siteId: item.siteId,
                    ip: item.ip,
                    status: 'open',
                    updatedAt: item.lastSeenAt ?? DateTime.now(),
                  );
              app.openConv(target);
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => ChatPage(conv: target)),
              );
            },
    );
  }

  Widget _buildQuickManageCard(Conversation conv) {
    return _card(
      title: '快捷管理',
      icon: Icons.tune_outlined,
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('置顶会话', style: TextStyle(fontSize: 14)),
            subtitle: const Text('固定在会话列表顶部优先展示', style: TextStyle(fontSize: 12)),
            value: _pinned,
            onChanged: _updatingQuickAction ? null : (v) => _togglePin(conv, v),
          ),
          const Divider(height: 1),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('标为未读', style: TextStyle(fontSize: 14)),
            subtitle: const Text('提醒后续继续跟进该访客', style: TextStyle(fontSize: 12)),
            value: _markedUnread,
            onChanged: _updatingQuickAction ? null : (v) => _toggleUnread(conv, v),
          ),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.download_outlined, color: Color(0xFF2974FF)),
            title: const Text('导出聊天记录', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            subtitle: const Text('支持导出 Excel (.xlsx) 或纯文本 (.txt)', style: TextStyle(fontSize: 12)),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => ExportHelper.exportSingleVisitor(
              context,
              conv.visitorId,
              displayName: conv.titleWithNote,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              !_profileLoaded
                  ? Icons.help_outline
                  : (_blocked ? Icons.lock_open_outlined : Icons.block_outlined),
              color: !_profileLoaded
                  ? const Color(0xFF9CA3AF)
                  : (_blocked ? const Color(0xFF059669) : const Color(0xFFDC2626)),
            ),
            title: Text(
              !_profileLoaded
                  ? '拉黑状态未就绪'
                  : (_blocked ? '解除拉黑' : '拉黑访客'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: !_profileLoaded
                    ? const Color(0xFF6B7280)
                    : (_blocked ? const Color(0xFF059669) : const Color(0xFFDC2626)),
              ),
            ),
            subtitle: !_profileLoaded
                ? Text(
                    _loading ? '正在获取最新拉黑状态…' : '拉黑状态加载失败，请点击上方重试后再操作',
                    style: const TextStyle(fontSize: 12),
                  )
                : (_blocked
                    ? Text(
                        [
                          if (_blockReason.isNotEmpty) '原因：$_blockReason',
                          if (_ipBlocked) '已封禁 IP',
                          if (_blockReason.isEmpty && !_ipBlocked) '当前处于拉黑状态',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12),
                      )
                    : const Text('拦截该访客消息，可选同步封禁 IP', style: TextStyle(fontSize: 12))),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: (!_profileLoaded || _updatingQuickAction) ? null : () => _handleBlockAction(conv),
          ),
        ],
      ),
    );
  }
}

class _ProfileBlockDialog extends StatefulWidget {
  final Conversation conv;
  final String initialReason;

  const _ProfileBlockDialog({
    required this.conv,
    required this.initialReason,
  });

  @override
  State<_ProfileBlockDialog> createState() => _ProfileBlockDialogState();
}

class _ProfileBlockDialogState extends State<_ProfileBlockDialog> {
  late final TextEditingController _reasonCtrl;
  bool _blockIp = false;

  @override
  void initState() {
    super.initState();
    _reasonCtrl = TextEditingController(text: widget.initialReason);
  }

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
            '拉黑后该访客将无法继续发送消息，当前会话会自动关闭。',
            style: TextStyle(fontSize: 13, color: Colors.grey[700]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonCtrl,
            maxLines: 2,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: '拉黑原因（可选）',
              hintText: '如：恶意刷屏、垃圾广告',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 6),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _blockIp,
            onChanged: (v) => setState(() => _blockIp = v ?? false),
            title: Text(
              conv.ip.isNotEmpty ? '同时封禁 IP（${conv.ip}）' : '同时封禁当前 IP',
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
