import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/update_service.dart';

/// 检查更新与在线升级页：
///   - 自动读取当前安装版本（versionName/versionCode/证书指纹）；
///   - 检查 GitHub `android-v*` Release（含 API 限流回退）；
///   - 流式下载显示进度 + SHA-256 校验；
///   - 安装前预检签名：签名一致 → 直接调起系统覆盖安装（保留登录与数据）；
///     签名不一致（仅限从旧随机签名包迁移到固定签名包这一次）→ 明确告知原因、支持导出安装包到系统「下载」目录后引导卸载重装，避免晦涩报错。
class AppUpdatePage extends StatefulWidget {
  final bool autoStartDownload;

  const AppUpdatePage({super.key, this.autoStartDownload = false});

  @override
  State<AppUpdatePage> createState() => _AppUpdatePageState();
}

class _AppUpdatePageState extends State<AppUpdatePage> with WidgetsBindingObserver {
  final UpdateService _service = UpdateService();

  InstalledAppInfo? _installed;
  UpdateCheckResult? _checkResult;
  VerifiedApk? _apk;

  bool _checking = false;
  bool _downloading = false;
  int _received = 0;
  int _total = 0;

  String _statusText = '';
  String _errorText = '';
  String _exportedLocation = '';
  bool _canInstallPackages = true;
  bool _waitingPermissionForInstall = false;

  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel('page disposed');
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionAndMaybeContinue();
    }
  }

  Future<void> _init() async {
    final installed = await _service.getInstalledInfo();
    final canInstall = await _service.canRequestPackageInstalls();
    if (!mounted) return;
    setState(() {
      _installed = installed;
      _canInstallPackages = canInstall;
    });
    await _checkUpdate();
  }

  Future<void> _refreshPermissionAndMaybeContinue() async {
    final canInstall = await _service.canRequestPackageInstalls();
    if (!mounted) return;
    setState(() => _canInstallPackages = canInstall);
    if (canInstall && _waitingPermissionForInstall && _apk != null && _apk!.signatureMatches) {
      _waitingPermissionForInstall = false;
      await _launchInstaller();
    }
  }

  String _friendlyError(Object e) {
    if (e is UpdateServiceException) return e.message;
    if (e is DioException) {
      if (e.type == DioExceptionType.cancel) return '已取消下载';
      if (e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
        return '网络连接超时，请稍后重试或换用 Wi-Fi/流量网络';
      }
      final code = e.response?.statusCode;
      if (code != null) return '请求失败（HTTP $code），请稍后重试';
      return '网络请求失败：请检查网络能否访问更新服务器';
    }
    return '操作失败：$e';
  }

  Future<void> _checkUpdate() async {
    if (_checking || _downloading) return;
    setState(() {
      _checking = true;
      _errorText = '';
      _statusText = '正在检查新版本…';
      if (_checkResult == null) _apk = null;
      _exportedLocation = '';
    });
    try {
      final res = await _service.checkForUpdate();
      if (!mounted) return;
      setState(() {
        _installed = res.current;
        _checkResult = res;
        _checking = false;
        _errorText = '';
        _statusText = '';
        if (!res.updateAvailable) _apk = null;
      });
      if (widget.autoStartDownload && res.updateAvailable && _apk == null) {
        await _startDownload();
      }
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _statusText = '';
        _errorText = _friendlyError(e);
      });
    }
  }

  Future<void> _startDownload() async {
    final info = _checkResult?.latest;
    if (info == null || _downloading) return;
    setState(() {
      _downloading = true;
      _received = 0;
      _total = info.apkSize;
      _errorText = '';
      _exportedLocation = '';
      _apk = null;
      _statusText = '正在下载安装包…';
    });
    _cancelToken = CancelToken();
    try {
      final apk = await _service.downloadAndVerify(
        info,
        cancelToken: _cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            if (total > 0) _total = total;
          });
        },
      );
      if (!mounted) return;
      final canInstall = await _service.canRequestPackageInstalls();
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _apk = apk;
        _canInstallPackages = canInstall;
        _statusText = '';
      });
      // 签名一致直接拉起系统安装器（用户也可以点页面上的按钮再次拉起）
      if (apk.signatureMatches && canInstall) {
        await _launchInstaller();
      } else if (apk.signatureMatches && !canInstall) {
        setState(() => _statusText = '安装包已下载并校验通过，请授予「安装未知应用」权限后自动开始安装');
      }
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusText = '';
        _errorText = e.type == DioExceptionType.cancel ? '已取消下载' : _friendlyError(e);
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusText = '';
        _errorText = _friendlyError(e);
      });
    }
  }

  Future<void> _onTapInstall() async {
    final apk = _apk;
    if (apk == null) return;
    if (!apk.signatureMatches) return; // 签名不一致走专门的引导流程
    if (!_canInstallPackages) {
      _waitingPermissionForInstall = true;
      final opened = await _service.openInstallPermissionSettings();
      if (!mounted) return;
      if (!opened) {
        setState(() => _errorText = '请前往手机系统设置 → 应用管理 → 客服工作台 → 安装未知应用，开启后返回本页');
      } else {
        setState(() => _statusText = '请在系统设置中允许「客服工作台」安装未知应用，开启后返回本页将自动继续安装');
      }
      return;
    }
    await _launchInstaller();
  }

  Future<void> _launchInstaller() async {
    final apk = _apk;
    if (apk == null || !mounted) return;
    try {
      await _service.installApk(apk.path);
      if (!mounted) return;
      setState(() {
        _statusText = '已唤起系统安装界面，请点击「更新/安装」（覆盖安装不会丢失聊天记录与登录状态）';
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _errorText = _friendlyError(e));
    }
  }

  Future<void> _exportAndUninstall() async {
    final apk = _apk;
    if (apk == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('最后卸载重装一次'),
        content: const Text(
          '当前安装的 App 用的是历史随机签名证书，与新版固定签名不同。Android 系统规定跨签名不能直接覆盖安装，所以这一步无法跳过。\n\n'
          '【重要提醒】卸载会清除本机 App 内保存的数据（含记住的账号密码），请确认记得登录密码。\n\n'
          '点「保存并卸载」后：\n'
          '1. 先把新安装包保存到手机系统的「下载」（Download）目录（卸载 App 不会删它）；\n'
          '2. 弹出系统卸载确认框，确认卸载；\n'
          '3. 到「文件管理 → 下载」点开刚导出的安装包完成安装。\n\n'
          '此后所有新版本签名固定，都能在本页直接在线覆盖升级，再也不需要卸载！',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存并卸载')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    try {
      final safeVer = apk.versionName.replaceAll(RegExp(r'[^0-9A-Za-z.]'), '');
      final name = 'csma-$safeVer-release.apk';
      final loc = await _service.exportToDownloads(apk.path, name);
      if (!mounted) return;
      setState(() => _exportedLocation = loc);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('安装包已保存到「下载」目录：$loc')),
      );
      await _service.openUninstallDialog();
      if (!mounted) return;
      setState(() => _statusText = '若已完成卸载，请到手机「文件管理 → 下载」中点击 $name 安装（文件已保存在该目录）');
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _errorText = _friendlyError(e));
    }
  }

  void _copyUrl(String url) {
    Clipboard.setData(ClipboardData(text: url));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('下载链接已复制，可粘贴到手机浏览器下载')),
    );
  }

  String _fmtBytes(int b) {
    if (b <= 0) return '未知大小';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final currentText = _installed?.displayVersion ?? '读取中…';
    final check = _checkResult;
    final latest = check?.latest;

    return Scaffold(
      appBar: AppBar(title: const Text('版本更新')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 0,
            color: Colors.white,
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE8F0FE),
                child: Icon(Icons.system_update, color: Color(0xFF2974FF)),
              ),
              title: const Text('当前已安装版本', style: TextStyle(fontSize: 14, color: Colors.grey)),
              subtitle: Text(currentText, style: const TextStyle(fontSize: 20, color: Colors.black87, fontWeight: FontWeight.w600)),
              trailing: TextButton.icon(
                onPressed: (_checking || _downloading) ? null : _checkUpdate,
                icon: _checking
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_checking ? '检查中' : '重新检查'),
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (_statusText.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10)),
              child: Text(_statusText, style: const TextStyle(color: Color(0xFF1E40AF), fontSize: 13, height: 1.45)),
            ),

          if (_errorText.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(10)),
              child: Text(_errorText, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13, height: 1.45)),
            ),

          if (check != null && !check.updateAvailable && _errorText.isEmpty)
            Card(
              elevation: 0,
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 44),
                    const SizedBox(height: 10),
                    const Text('当前已是最新版本', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    if (latest != null) ...[
                      const SizedBox(height: 6),
                      Text('最新发布：v${latest.versionName}（标签 ${latest.tagName}）', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                    const SizedBox(height: 8),
                    const Text('本 App 已从固定证书签名版本起，后续升级均可直接在线覆盖安装。',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            ),

          if (check != null && check.updateAvailable && latest != null) ...[
            Card(
              elevation: 0,
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: const Color(0xFFE8F0FE), borderRadius: BorderRadius.circular(6)),
                          child: const Text('发现新版本', style: TextStyle(fontSize: 12, color: Color(0xFF2974FF), fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('v${latest.versionName}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        ),
                        Text(_fmtBytes(_total > 0 ? _total : latest.apkSize), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('更新标签：${latest.tagName}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    if (latest.notes.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 180),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8)),
                        child: SingleChildScrollView(
                          child: SelectableText(latest.notes, style: const TextStyle(fontSize: 13, height: 1.45)),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),

                    if (_downloading) ...[
                      LinearProgressIndicator(
                        value: _total > 0 ? (_received / _total).clamp(0.0, 1.0).toDouble() : null,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _total > 0
                                ? '${(_received * 100 / _total).toStringAsFixed(1)}%（${_fmtBytes(_received)} / ${_fmtBytes(_total)}）'
                                : '已下载 ${_fmtBytes(_received)}',
                            style: const TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                          TextButton(
                            onPressed: () => _cancelToken?.cancel('user cancel'),
                            child: const Text('取消下载', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ] else if (_apk != null) ...[
                      if (_apk!.signatureMatches)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.verified, color: Color(0xFF10B981), size: 18),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Text('下载校验通过 · 签名证书一致（覆盖安装保留数据）',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF059669))),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (!_canInstallPackages)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Text('尚未开启「安装未知应用」权限', style: TextStyle(fontSize: 12, color: Colors.orange.shade800)),
                              ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2974FF), minimumSize: const Size.fromHeight(46)),
                              onPressed: _onTapInstall,
                              icon: const Icon(Icons.install_mobile),
                              label: Text(_canInstallPackages ? '立即安装（覆盖升级）' : '去授权安装权限并安装'),
                            ),
                            TextButton(onPressed: _startDownload, child: const Text('重新下载安装包', style: TextStyle(fontSize: 12))),
                          ],
                        )
                      else
                        _buildSignatureMismatchBox(),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2974FF), minimumSize: const Size.fromHeight(46)),
                          onPressed: _startDownload,
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('下载并在线升级'),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextButton.icon(
                            onPressed: () => _copyUrl(latest.apkUrl),
                            icon: const Icon(Icons.link, size: 16),
                            label: const Text('复制下载链接', style: TextStyle(fontSize: 12)),
                          ),
                          TextButton.icon(
                            onPressed: () => _copyUrl(latest.downloadPageUrl),
                            icon: const Icon(Icons.open_in_new, size: 16),
                            label: const Text('复制发布页链接', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFF3F4F6), borderRadius: BorderRadius.circular(10)),
            child: const Text(
              '升级说明：\n'
              '· 升级包来源：GitHub 官方仓库 Release（android-v*），下载后自动做 SHA-256 完整性校验与签名预检。\n'
              '· 从固定签名版本起，每次 GitHub Actions 发布都使用同一把签名密钥，后续版本可直接在 App 内下载并覆盖安装。\n'
              '· 若国内直连 GitHub 下载较慢，可点「复制下载链接」用浏览器或代理下载。',
              style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSignatureMismatchBox() {
    final apk = _apk!;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 20),
              SizedBox(width: 6),
              Expanded(
                child: Text('签名证书不同（旧版历史遗留问题）',
                    style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFB45309))),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '您当前安装的版本使用的是每次构建随机变化的调试签名，与新发布版的固定签名证书不一致，系统不允许直接覆盖安装。\n'
            '这是最后一次需要卸载重装：迁移到固定签名后，后续在线升级都不再需要卸载！',
            style: TextStyle(fontSize: 12, color: Colors.black87, height: 1.45),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
              onPressed: _exportAndUninstall,
              icon: const Icon(Icons.save_alt),
              label: const Text('保存安装包到「下载」目录并卸载旧版'),
            ),
          ),
          TextButton(
            onPressed: () async {
              try {
                await _service.installApk(apk.path);
              } on Exception catch (e) {
                if (!mounted) return;
                setState(() => _errorText = _friendlyError(e));
              }
            },
            child: const Text('仍尝试直接调起系统安装界面', style: TextStyle(fontSize: 12)),
          ),
          if (_exportedLocation.isNotEmpty)
            Text('已导出到：$_exportedLocation\n请卸载后到「文件管理 → 下载」点击安装。',
                style: const TextStyle(fontSize: 12, color: Color(0xFF065F46), height: 1.4)),
        ],
      ),
    );
  }
}
