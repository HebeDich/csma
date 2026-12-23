import 'package:flutter/material.dart';
import '../config/settings.dart';
import '../utils/emoji_data.dart';

/// 客服聊天 Emoji 选择面板，支持中英文关键词搜索、最近使用与 5 大分类。
class EmojiPickerSheet extends StatefulWidget {
  const EmojiPickerSheet({super.key});

  static Future<String?> show(BuildContext context) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => const EmojiPickerSheet(),
    );
  }

  @override
  State<EmojiPickerSheet> createState() => _EmojiPickerSheetState();
}

class _EmojiPickerSheetState extends State<EmojiPickerSheet> {
  final _searchCtrl = TextEditingController();
  List<String> _recent = const [];
  String _activeCatId = emojiCategories.first.id;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final saved = await Settings.getRecentEmojis();
    if (!mounted) return;
    setState(() => _recent = normalizeRecentEmojis(saved));
  }

  Future<void> _pick(String emoji) async {
    final next = recordRecentEmoji(_recent, emoji);
    await Settings.setRecentEmojis(next);
    if (!mounted) return;
    Navigator.of(context).pop(emoji);
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.62;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final searchHits = filterEmojis(_query);
    final activeCat = emojiCategories.firstWhere(
      (c) => c.id == _activeCatId,
      orElse: () => emojiCategories.first,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, minHeight: 300),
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
                  const Icon(Icons.emoji_emotions_outlined, size: 20, color: Color(0xFF2974FF)),
                  const SizedBox(width: 6),
                  const Text(
                    '选择表情',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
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
                  hintText: '搜索表情（支持中英文，如：赞、谢谢、ok）',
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
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (searchHits == null)
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  children: [
                    for (final cat in emojiCategories)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(cat.label, style: const TextStyle(fontSize: 12)),
                          selected: _activeCatId == cat.id,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          selectedColor: const Color(0xFFE0ECFF),
                          onSelected: (_) => setState(() => _activeCatId = cat.id),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            const Divider(height: 1),
            Expanded(
              child: searchHits != null
                  ? _buildGrid(searchHits, emptyText: '未找到匹配的表情')
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                      children: [
                        if (_recent.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.only(left: 4, bottom: 6),
                            child: Text(
                              '最近使用',
                              style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                            ),
                          ),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: _recent
                                .map((em) => _emojiButton(em, findEmojiItem(em)?.label ?? ''))
                                .toList(growable: false),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 6),
                          child: Text(
                            activeCat.label,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                          ),
                        ),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: activeCat.items
                              .map((item) => _emojiButton(item.emoji, item.label))
                              .toList(growable: false),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(List<EmojiItem> items, {required String emptyText}) {
    if (items.isEmpty) {
      return Center(
        child: Text(emptyText, style: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF))),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: items.map((e) => _emojiButton(e.emoji, e.label)).toList(growable: false),
      ),
    );
  }

  Widget _emojiButton(String emoji, String tooltip) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => _pick(emoji),
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Text(emoji, style: const TextStyle(fontSize: 25)),
          ),
        ),
      ),
    );
  }
}
