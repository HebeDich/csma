import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../api/http_client.dart';
import '../api/models.dart';
import '../pages/image_viewer_page.dart';
import '../state/app_state.dart';
import '../utils/emoji_data.dart';

String _resolveUrl(String backendUrl, String mediaUrl) {
  final m = mediaUrl.trim();
  if (m.startsWith('http://') || m.startsWith('https://')) {
    return m;
  }
  final base = backendUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  if (m.isEmpty) return base;
  final path = m.startsWith('/') ? m : '/$m';
  return '$base$path';
}

class MessageBubble extends StatelessWidget {
  final Message msg;
  final bool isMine;
  final bool showRead;
  final bool showDeliveryStatus;
  final String backendUrl;
  final String? token;
  final VoidCallback? onRetry;
  final VoidCallback? onRecall;
  final VoidCallback? onRejectAi;

  const MessageBubble({
    super.key,
    required this.msg,
    required this.isMine,
    required this.backendUrl,
    this.showRead = false,
    this.showDeliveryStatus = false,
    this.token,
    this.onRetry,
    this.onRecall,
    this.onRejectAi,
  });

  String? _resolveToken(BuildContext context) {
    if (token != null && token!.isNotEmpty) return token;
    try {
      return context.read<AppState>().token;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (msg.recalled) {
      final recallText = msg.sender == 'agent' ? '你撤回了一条消息' : '对方撤回了一条消息';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFE5E7EB),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              recallText,
              style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
            ),
          ),
        ),
      );
    }

    final isSys = msg.isSys && !msg.isPageNavigation;
    // [144] AI 客服独立配色（青绿系），与人工客服气泡区分开
    final isAi = msg.isAi;
    final bubbleColor = isMine
        ? const Color(0xFF2974FF)
        : (isAi ? const Color(0xFFECFDF5) : (isSys ? const Color(0xFFF3F4F6) : Colors.white));
    final bubbleBorder = isMine
        ? null
        : Border.all(color: isAi ? const Color(0xFFD1FAE5) : const Color(0xFFE5E7EB));

    final bubble = GestureDetector(
      onLongPress: () => _showActionSheet(context),
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMine ? 16 : 4),
            bottomRight: Radius.circular(isMine ? 4 : 16),
          ),
          border: bubbleBorder,
          boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 2, offset: Offset(0, 1))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _content(context),
            if (isAi) _buildAiFooter(),
          ],
        ),
      ),
    );

    final statusWidget = isMine ? _buildSendStatus() : null;
    final aiLabel = msg.aiName.isNotEmpty ? msg.aiName : 'AI 客服';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          // [144] AI 消息在气泡上方显示 AI 名称标签，客服一眼分清是机器还是自己
          if (isAi)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 3),
              child: Text(
                aiLabel,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF059669),
                ),
              ),
            ),
          if (statusWidget != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                statusWidget,
                const SizedBox(width: 6),
                Flexible(child: bubble),
              ],
            )
          else
            bubble,
          if (isMine && (showDeliveryStatus || showRead) && !msg.recalled)
            _buildDeliveryFooter(),
        ],
      ),
    );
  }

  Widget _buildAiFooter() {
    if (msg.aiRejected) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline, size: 13, color: Color(0xFF9CA3AF)),
            SizedBox(width: 4),
            Text(
              '已标记纠错并转人工',
              style: TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: onRejectAi,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFFD1FAE5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.support_agent, size: 13, color: Color(0xFF047857)),
              SizedBox(width: 4),
              Text(
                '答得不对 · 转人工',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF047857),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeliveryFooter() {
    final status = msg.effectiveStatus;
    final label = msg.deliveryStatusLabel;
    Color color;
    switch (status) {
      case 'failed':
        color = const Color(0xFFDC2626);
        break;
      case 'read':
        color = const Color(0xFF2974FF);
        break;
      case 'delivered':
        color = const Color(0xFF059669);
        break;
      default:
        color = Colors.grey[600]!;
        break;
    }
    final child = Padding(
      padding: const EdgeInsets.only(top: 2, right: 4),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );
    if (status == 'failed' && onRetry != null) {
      return GestureDetector(onTap: onRetry, child: child);
    }
    return child;
  }

  Widget? _buildSendStatus() {
    if (msg.sendStatus == 'sending') {
      return const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 1.8),
      );
    }
    if (msg.sendStatus == 'failed') {
      return GestureDetector(
        onTap: onRetry,
        child: const Tooltip(
          message: '发送失败，点击重发',
          child: Icon(Icons.error, size: 18, color: Colors.red),
        ),
      );
    }
    return null;
  }

  String _copyableText() {
    if (msg.content.isNotEmpty) return msg.content;
    if (msg.mediaUrl.isNotEmpty) return _resolveUrl(backendUrl, msg.mediaUrl);
    return '';
  }

  void _showActionSheet(BuildContext context) {
    final copyText = _copyableText();
    final canCopy = copyText.isNotEmpty;
    final canRecall = msg.canRecall && onRecall != null;
    final canRejectAi = msg.isAi && !msg.aiRejected && onRejectAi != null;
    if (!canCopy && !canRecall && !canRejectAi) return;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canCopy)
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('复制内容'),
                onTap: () {
                  Navigator.pop(ctx);
                  _copyMessage(context);
                },
              ),
            if (canRecall)
              ListTile(
                leading: const Icon(Icons.undo_rounded, color: Color(0xFFD97706)),
                title: const Text('撤回消息（2分钟内）'),
                onTap: () {
                  Navigator.pop(ctx);
                  onRecall!();
                },
              ),
            if (canRejectAi)
              ListTile(
                leading: const Icon(Icons.support_agent, color: Color(0xFF059669)),
                title: const Text('答得不对（转人工）'),
                onTap: () {
                  Navigator.pop(ctx);
                  onRejectAi!();
                },
              ),
          ],
        ),
      ),
    );
  }

  // 复制：文本优先，文件/图片复制完整 URL 方便用户在浏览器粘贴打开
  void _copyMessage(BuildContext context) {
    final text = _copyableText();
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制'),
        duration: Duration(milliseconds: 1000),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openAttachment(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final tempDir = await getTemporaryDirectory();
      final rawName = msg.mediaName.isNotEmpty
          ? msg.mediaName
          : msg.mediaUrl.split('/').last.split('?').first;
      final safeName = rawName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final baseName = safeName.isNotEmpty
          ? safeName
          : 'attachment_${DateTime.now().millisecondsSinceEpoch}';
      final safeId = msg.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final fileName = safeId.isNotEmpty ? '${safeId}_$baseName' : baseName;
      final savePath = '${tempDir.path}${Platform.pathSeparator}$fileName';

      messenger?.showSnackBar(
        const SnackBar(
          content: Text('正在下载附件…'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      await Api.downloadFile(_resolveUrl(backendUrl, msg.mediaUrl), savePath);
      final res = await OpenFilex.open(savePath);
      if (res.type != ResultType.done) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text('无法打开附件：${res.message}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('下载附件失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _content(BuildContext context) {
    final hasMedia = msg.mediaUrl.isNotEmpty;
    if (hasMedia && msg.mediaKind == 'image') {
      final authToken = _resolveToken(context);
      final authHeaders = (authToken != null && authToken.isNotEmpty)
          ? <String, String>{'Authorization': 'Bearer $authToken'}
          : null;
      final fullUrl = _resolveUrl(backendUrl, msg.mediaUrl);
      return GestureDetector(
        // 点击图片 → 全屏图片查看器 (photo_view: 双指缩放 / 拖动 / 双击放大)
        onTap: () => ImageViewerPage.open(context, fullUrl, token: authToken),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(
            fullUrl,
            headers: authHeaders,
            width: 220,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Text(msg.mediaName, style: _textStyle()),
          ),
        ),
      );
    }
    if (hasMedia) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openAttachment(context),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.attach_file, size: 16, color: isMine ? Colors.white : Colors.grey[800]),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                msg.mediaName.isNotEmpty ? msg.mediaName : '附件',
                style: _textStyle().copyWith(decoration: TextDecoration.underline),
              ),
            ),
          ],
        ),
      );
    }
    final isPureEmoji = isEmojiOnlyMessage(msg.content);
    if (isPureEmoji) {
      return Text(
        msg.content,
        style: _textStyle().copyWith(fontSize: 28, height: 1.25),
      );
    }
    return Text(msg.content, style: _textStyle());
  }

  TextStyle _textStyle() => TextStyle(
        color: isMine ? Colors.white : const Color(0xFF2C3034),
        fontSize: 14,
        height: 1.5,
      );
}

class TimeDivider extends StatelessWidget {
  final DateTime ts;
  const TimeDivider({super.key, required this.ts});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(ts.year, ts.month, ts.day);
    String label;
    if (d == today) {
      label = '今天 ' + DateFormat('HH:mm').format(ts);
    } else if (d == today.subtract(const Duration(days: 1))) {
      label = '昨天 ' + DateFormat('HH:mm').format(ts);
    } else {
      label = DateFormat('MM-dd HH:mm').format(ts);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFFE5E7EB),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
        ),
      ),
    );
  }
}
