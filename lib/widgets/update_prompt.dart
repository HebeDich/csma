import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/update_service.dart';
import '../pages/update_page.dart';

const String _kAutoUpdateLastCheckKey = 'cs_auto_update_last_check_ms';
const String _kAutoUpdateDisabledKey = 'cs_auto_update_disabled';

/// 启动时静默检查一次更新（节流 12 小时，仅在有新版本时弹一次提示框，不打扰日常使用）。
Future<void> maybeAutoCheckUpdate(BuildContext context) async {
  if (!Platform.isAndroid) return;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_kAutoUpdateDisabledKey) == true) return;
  final last = prefs.getInt(_kAutoUpdateLastCheckKey) ?? 0;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - last < 12 * 3600 * 1000) return;
  // 先记时间，防并发/重入重复弹
  await prefs.setInt(_kAutoUpdateLastCheckKey, now);

  try {
    final res = await UpdateService().checkForUpdate();
    if (!res.updateAvailable || res.latest == null) return;
    if (!context.mounted) return;
    final info = res.latest!;
    final notes = info.notes.trim();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('发现新版本 v${info.versionName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前版本：${res.current.displayVersion}'),
            const SizedBox(height: 8),
            if (notes.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: Text(notes, style: const TextStyle(fontSize: 13, color: Colors.black87, height: 1.4)),
                ),
              )
            else
              const Text('新版本已发布，点击「去更新」在线下载安装。'),
            const SizedBox(height: 8),
            const Text('新版本支持 App 内自动下载、校验后直接覆盖升级。', style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
            },
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: () async {
              await prefs.setBool(_kAutoUpdateDisabledKey, true);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('不再自动提醒', style: TextStyle(color: Colors.grey)),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AppUpdatePage()),
              );
            },
            child: const Text('去更新'),
          ),
        ],
      ),
    );
  } on Exception {
    // 静默检查失败不打扰用户
  }
}
