import 'package:flutter/material.dart';
import '../api/http_client.dart';
import '../api/models.dart';

/// 从当前会话提炼问答并存入 AI 知识库，对齐 Web 端 admin/src/modules/kbFromConv.js。
class KBFromConvSheet extends StatefulWidget {
  final String convId;
  final bool isAdmin;

  const KBFromConvSheet({
    super.key,
    required this.convId,
    required this.isAdmin,
  });

  static Future<KBFromConvSaveResult?> show(
    BuildContext context, {
    required String convId,
    required bool isAdmin,
  }) {
    return showModalBottomSheet<KBFromConvSaveResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => KBFromConvSheet(convId: convId, isAdmin: isAdmin),
    );
  }

  @override
  State<KBFromConvSheet> createState() => _KBFromConvSheetState();
}

class _EditableKBItem {
  final KBFromConvItem raw;
  bool checked;
  final Set<String> selectedPartIds;
  final TextEditingController questionCtrl;
  final TextEditingController answerCtrl;
  bool answerEditedManually = false;

  _EditableKBItem({
    required this.raw,
    required this.checked,
    required this.selectedPartIds,
    required String question,
    required String answer,
  })  : questionCtrl = TextEditingController(text: question),
        answerCtrl = TextEditingController(text: answer);

  void dispose() {
    questionCtrl.dispose();
    answerCtrl.dispose();
  }

  String get combinedFromParts {
    final lines = raw.answerParts
        .where((p) => selectedPartIds.contains(p.msgId))
        .map((p) => p.content.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  bool get hasEdited =>
      questionCtrl.text.trim() != raw.question.trim() ||
      answerCtrl.text.trim() != combinedFromParts.trim();

  bool get allSelectedFromAi {
    final picked = raw.answerParts
        .where((p) => selectedPartIds.contains(p.msgId))
        .toList();
    return picked.isNotEmpty && picked.every((p) => p.sender == 'ai');
  }

  bool willBePending(bool isAdmin) {
    if (isAdmin) return false;
    if (raw.needsReview || allSelectedFromAi) return true;
    if (hasEdited) return true;
    return false;
  }
}

class _KBFromConvSheetState extends State<KBFromConvSheet> {
  static const int _maxQuestion = 500;
  static const int _maxAnswer = 2000;
  static const int _minEffectiveAnswer = 3;
  static const int _maxItems = 50;

  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<_EditableKBItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rawList = await Api.previewKBFromConv(widget.convId);
      if (!mounted) return;
      for (final old in _items) {
        old.dispose();
      }
      final defaultCheckAll = rawList.length == 1 && rawList.first.answerParts.length == 1;
      _items = rawList.map((raw) {
        final defaultParts = raw.answerParts.map((p) => p.msgId).where((id) => id.isNotEmpty).toSet();
        return _EditableKBItem(
          raw: raw,
          checked: defaultCheckAll,
          selectedPartIds: defaultParts,
          question: raw.question,
          answer: raw.answer,
        );
      }).toList();
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取可提炼问答失败：$e';
      });
    }
  }

  int get _checkedCount => _items.where((e) => e.checked).length;

  void _toggleAll(bool checked) {
    setState(() {
      for (final it in _items) {
        it.checked = checked;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final picked = _items.where((e) => e.checked).toList();
    if (picked.isEmpty) {
      _showSnack('请至少勾选 1 条问答');
      return;
    }
    if (picked.length > _maxItems) {
      _showSnack('单次最多存入 $_maxItems 条问答');
      return;
    }
    final payload = <Map<String, dynamic>>[];
    for (var i = 0; i < picked.length; i++) {
      final it = picked[i];
      final q = it.questionCtrl.text.trim();
      final a = it.answerCtrl.text.trim();
      if (it.selectedPartIds.isEmpty) {
        _showSnack('第 ${i + 1} 条至少保留 1 条回复消息');
        return;
      }
      if (q.isEmpty || q.runes.length > _maxQuestion) {
        _showSnack('第 ${i + 1} 条问题长度需为 1~$_maxQuestion 字');
        return;
      }
      if (a.isEmpty || a.runes.length > _maxAnswer) {
        _showSnack('第 ${i + 1} 条回答长度需为 1~$_maxAnswer 字');
        return;
      }
      final effective = a.replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
      if (effective.runes.length < _minEffectiveAnswer) {
        _showSnack('第 ${i + 1} 条回答有效内容过短（至少 $_minEffectiveAnswer 字）');
        return;
      }
      final entry = <String, dynamic>{
        'answer_msg_id': it.raw.answerMsgId,
        'selected_msg_ids': it.raw.answerParts
            .where((p) => it.selectedPartIds.contains(p.msgId))
            .map((p) => p.msgId)
            .toList(),
      };
      if (q != it.raw.question.trim()) entry['question'] = q;
      if (a != it.combinedFromParts.trim()) entry['answer'] = a;
      payload.add(entry);
    }

    setState(() => _saving = true);
    try {
      final res = await Api.saveKBFromConv(widget.convId, payload);
      if (!mounted) return;
      Navigator.of(context).pop(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('存入失败：$e');
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.86;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final allChecked = _items.isNotEmpty && _checkedCount == _items.length;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, minHeight: 320),
        child: Column(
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
                  const Icon(Icons.auto_stories_outlined, size: 20, color: Color(0xFF059669)),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '提炼问答存入 AI 知识库',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_items.isNotEmpty)
                    TextButton(
                      onPressed: () => _toggleAll(!allChecked),
                      child: Text(allChecked ? '取消全选' : '全选'),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFDC2626))),
                                const SizedBox(height: 12),
                                FilledButton.tonal(onPressed: _load, child: const Text('重试')),
                              ],
                            ),
                          ),
                        )
                      : _items.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                  '当前会话暂无可提炼的有效问答对（需要访客提问与客服有效文字回复）',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                              itemCount: _items.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 10),
                              itemBuilder: (_, i) => _buildCard(_items[i], i),
                            ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '已选 $_checkedCount / ${_items.length} 条',
                      style: const TextStyle(fontSize: 13, color: Color(0xFF4B5563)),
                    ),
                  ),
                  FilledButton(
                    onPressed: (_saving || _checkedCount == 0) ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('存入知识库'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(_EditableKBItem item, int index) {
    final pending = item.willBePending(widget.isAdmin);
    final isUpdate = item.raw.kbId > 0;
    return Container(
      decoration: BoxDecoration(
        color: item.checked ? const Color(0xFFF8FAFF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: item.checked ? const Color(0xFF93C5FD) : const Color(0xFFE5E7EB),
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: item.checked,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => setState(() => item.checked = v ?? false),
              ),
              Text(
                '问答 #${index + 1}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 6),
              if (isUpdate)
                _tag('将更新已有条目', const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
              if (pending)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: _tag('提交后待审核', const Color(0xFFB45309), const Color(0xFFFEF3C7)),
                ),
            ],
          ),
          if (item.raw.answerParts.length > 1) ...[
            const SizedBox(height: 6),
            const Text(
              '包含回复分段（可取消勾选无关寒暄）：',
              style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 4),
            for (final part in item.raw.answerParts)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: item.selectedPartIds.contains(part.msgId),
                onChanged: (v) {
                  setState(() {
                    if (v == true) {
                      item.selectedPartIds.add(part.msgId);
                    } else {
                      item.selectedPartIds.remove(part.msgId);
                    }
                    if (!item.answerEditedManually) {
                      item.answerCtrl.text = item.combinedFromParts;
                    }
                  });
                },
                title: Text(
                  part.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: item.questionCtrl,
            maxLength: _maxQuestion,
            minLines: 1,
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '访客问题',
              isDense: true,
              counterText: '',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: item.answerCtrl,
            maxLength: _maxAnswer,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) {
              item.answerEditedManually = true;
              setState(() {});
            },
            decoration: const InputDecoration(
              labelText: '标准回答',
              isDense: true,
              counterText: '',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tag(String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(text, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}
