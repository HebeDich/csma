import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../state/app_state.dart';
import '../widgets/glass.dart';
import 'chat_page.dart';

/// 全局聊天记录搜索页，对齐 Web 端 GET /api/agent/search。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  bool _loading = false;
  String? _error;
  String _lastQuery = '';
  List<SearchHit> _hits = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _lastQuery = '';
        _hits = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    if (q.runes.length < 2) {
      setState(() {
        _lastQuery = q;
        _hits = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _doSearch(q));
  }

  Future<void> _doSearch(String raw) async {
    final q = raw.trim();
    if (q.runes.length < 2) {
      setState(() {
        _lastQuery = q;
        _hits = const [];
        _error = '请输入至少 2 个字符进行搜索';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _lastQuery = q;
    });
    try {
      final res = await Api.searchMessages(q, limit: 40);
      if (!mounted || _lastQuery != q) return;
      setState(() {
        _hits = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _lastQuery != q) return;
      setState(() {
        _loading = false;
        _error = '搜索失败：$e';
      });
    }
  }

  void _openHit(SearchHit hit) {
    final state = context.read<AppState>();
    final found = state.findConvById(hit.convId) ??
        (hit.visitorId.isNotEmpty ? state.findConvByVisitorId(hit.visitorId) : null);
    final conv = found ??
        Conversation(
          id: hit.convId,
          visitorId: hit.visitorId,
          identifier: hit.identifier,
          status: 'open',
          startedAt: hit.createdAt,
          updatedAt: hit.createdAt,
        );
    state.openConv(conv);
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatPage(conv: conv)),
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

  @override
  Widget build(BuildContext context) {
    final q = _ctrl.text.trim();
    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: const GlassBar(border: false, child: SizedBox.expand()),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20, color: Color(0xFF1C1C1E)),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _onChanged,
            onSubmitted: _doSearch,
            decoration: InputDecoration(
              hintText: '搜索聊天内容（至少 2 个字）…',
              prefixIcon: const Icon(Icons.search, size: 19),
              suffixIcon: q.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _ctrl.clear();
                        _onChanged('');
                      },
                    )
                  : null,
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
              ),
            ),
          ),
        ),
      ),
      body: _buildBody(q),
    );
  }

  Widget _buildBody(String q) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => _doSearch(_ctrl.text),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (q.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.manage_search, size: 54, color: Color(0xFF9CA3AF)),
            SizedBox(height: 10),
            Text(
              '输入关键词搜索全部历史聊天记录',
              style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
          ],
        ),
      );
    }
    if (q.runes.length < 2) {
      return const Center(
        child: Text(
          '请继续输入，至少 2 个字开始搜索',
          style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
        ),
      );
    }
    if (_hits.isEmpty) {
      return Center(
        child: Text(
          '未找到包含「$_lastQuery」的消息',
          style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      itemCount: _hits.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final hit = _hits[i];
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    hit.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _fmt(hit.createdAt),
                  style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(right: 6, top: 1),
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF4FF),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      hit.senderLabel,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF2974FF),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      hit.snippet,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Color(0xFF4B5563), height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18, color: Color(0xFF9CA3AF)),
            onTap: () => _openHit(hit),
          ),
        );
      },
    );
  }
}
