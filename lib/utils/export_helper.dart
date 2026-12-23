import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import '../api/http_client.dart';

/// 导出单客或批量客户聊天记录（xlsx / txt），下载到临时目录后调用系统打开。
class ExportHelper {
  static Future<String?> pickFormat(BuildContext context, {String title = '导出聊天记录'}) {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined, color: Color(0xFF059669)),
              title: const Text('导出为 Excel (.xlsx)'),
              subtitle: const Text('适合统计、筛选与存档'),
              onTap: () => Navigator.pop(ctx, 'xlsx'),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined, color: Color(0xFF2974FF)),
              title: const Text('导出为纯文本 (.txt)'),
              subtitle: const Text('按时间顺序纯文本对话记录'),
              onTap: () => Navigator.pop(ctx, 'txt'),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> exportSingleVisitor(
    BuildContext context,
    String visitorId, {
    String? displayName,
  }) async {
    final fmt = await pickFormat(context, title: '导出客户聊天记录');
    if (fmt == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('正在导出聊天记录…'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
    try {
      final dir = await getTemporaryDirectory();
      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final rawLabel = (displayName ?? visitorId).trim();
      final safeLabel = rawLabel.replaceAll(RegExp(r'[^a-zA-Z0-9_\u4e00-\u9fa5-]'), '_');
      final shortLabel = safeLabel.length > 24 ? safeLabel.substring(0, 24) : safeLabel;
      final fileName = 'chat_${shortLabel.isNotEmpty ? shortLabel : 'visitor'}_$stamp.$fmt';
      final savePath = '${dir.path}${Platform.pathSeparator}$fileName';
      await Api.exportVisitor(visitorId, savePath, format: fmt);
      final res = await OpenFilex.open(savePath);
      if (res.type != ResultType.done) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text('已导出到 $fileName，无法自动打开：${res.message}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('导出失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  static Future<void> exportMultipleVisitors(
    BuildContext context,
    List<String> visitorIds, {
    int maxCount = 50,
  }) async {
    if (visitorIds.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (visitorIds.length > maxCount) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('单次最多批量导出 $maxCount 位客户（当前已选 ${visitorIds.length} 位）'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final fmt = await pickFormat(context, title: '批量导出 ${visitorIds.length} 位客户聊天记录');
    if (fmt == null || !context.mounted) return;
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('正在生成导出文件…'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
    try {
      final dir = await getTemporaryDirectory();
      final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final fileName = 'chats_batch_${visitorIds.length}_$stamp.$fmt';
      final savePath = '${dir.path}${Platform.pathSeparator}$fileName';
      await Api.exportVisitors(visitorIds, savePath, format: fmt);
      final res = await OpenFilex.open(savePath);
      if (res.type != ResultType.done) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text('已导出到 $fileName，无法自动打开：${res.message}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('批量导出失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}
