import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../config/settings.dart';
import 'update_logic.dart';

class UpdateServiceException implements Exception {
  final String message;
  UpdateServiceException(this.message);
  @override
  String toString() => message;
}

/// 当前已安装应用的信息（Android 从原生读取真实 versionName/versionCode/签名证书指纹）。
class InstalledAppInfo {
  final String packageName;
  final String versionName;
  final int versionCode;
  final String certSha256;

  const InstalledAppInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.certSha256,
  });

  String get displayVersion =>
      versionCode > 0 ? 'v$versionName ($versionCode)' : 'v$versionName';
}

/// 代理节点可用性/延迟测试结果。
class ProxyTestResult {
  final bool ok;
  final int? latencyMs;
  final int? statusCode;
  final String? error;

  const ProxyTestResult({
    required this.ok,
    this.latencyMs,
    this.statusCode,
    this.error,
  });
}

/// 检查结果。
class UpdateCheckResult {
  final InstalledAppInfo current;
  final UpdateInfo? latest;
  final bool updateAvailable;
  final String source;
  final String proxyPrefix;

  const UpdateCheckResult({
    required this.current,
    required this.latest,
    required this.updateAvailable,
    required this.source,
    this.proxyPrefix = '',
  });
}

/// 下载完成且经校验的 APK。
class VerifiedApk {
  final String path;
  final String sha256;
  final Map<String, dynamic> inspection;

  const VerifiedApk({
    required this.path,
    required this.sha256,
    required this.inspection,
  });

  bool get signatureMatches => inspection['signature_matches'] == true;
  bool get isSamePackage => inspection['is_same_package'] == true;
  bool get isUpgrade => inspection['is_upgrade'] == true;
  String get versionName => (inspection['version_name'] ?? '').toString();
  int get versionCode {
    final v = inspection['version_code'];
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

Map<String, dynamic> _asStringMap(dynamic raw) {
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  return <String, dynamic>{};
}

Map<String, dynamic> _jsonMap(dynamic raw) {
  if (raw is Map) return _asStringMap(raw);
  if (raw is String) {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return _asStringMap(decoded);
  }
  throw UpdateServiceException('服务端返回格式不正确');
}

/// 在线升级服务：检查 GitHub Release + 下载校验 + 原生安装/签名预检。
class UpdateService {
  static final MethodChannel _channel = const MethodChannel('com.customservice.app/update');

  static Dio _newDio({Duration? receiveTimeout}) {
    return Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: receiveTimeout ?? const Duration(seconds: 15),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'csma-android-updater',
      },
    ));
  }

  bool get isAndroid => Platform.isAndroid;

  Future<String> getProxyPrefix() async {
    final raw = await Settings.getUpdateProxyPrefix();
    return normalizeGithubProxyPrefix(raw) ?? '';
  }

  Future<void> setProxyPrefix(String prefix) async {
    final norm = normalizeGithubProxyPrefix(prefix);
    if (norm == null) {
      throw UpdateServiceException('代理地址格式无效，请输入 http:// 或 https:// 开头的域名地址');
    }
    await Settings.setUpdateProxyPrefix(norm);
  }

  Future<String> getCustomProxy() async {
    final raw = await Settings.getUpdateCustomProxy();
    return normalizeGithubProxyPrefix(raw) ?? '';
  }

  Future<void> setCustomProxy(String prefix) async {
    final norm = normalizeGithubProxyPrefix(prefix);
    if (norm == null) {
      throw UpdateServiceException('自定义代理地址格式无效，请输入 http:// 或 https:// 开头的域名地址');
    }
    await Settings.setUpdateCustomProxy(norm);
  }

  Future<InstalledAppInfo> getInstalledInfo() async {
    if (!Platform.isAndroid) {
      return const InstalledAppInfo(
        packageName: kExpectedAndroidPackage,
        versionName: '1.3.3',
        versionCode: 7,
        certSha256: '',
      );
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('getInstalledInfo');
      final m = _asStringMap(raw);
      return InstalledAppInfo(
        packageName: (m['package_name'] ?? '').toString(),
        versionName: (m['version_name'] ?? '').toString(),
        versionCode: _toInt(m['version_code']),
        certSha256: (m['cert_sha256'] ?? '').toString(),
      );
    } on PlatformException {
      return const InstalledAppInfo(
        packageName: kExpectedAndroidPackage,
        versionName: '1.3.3',
        versionCode: 7,
        certSha256: '',
      );
    }
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  /// 检查更新：
  ///   首选 GitHub Releases API（筛选 android-v* 标签）；若被 API 限流/超时（国内手机网络常见），
  ///   自动回退抓取 `releases/latest` 的 302 Location（支持走用户所选代理，且代理失败时再兜底直连）。
  Future<UpdateCheckResult> checkForUpdate({
    bool includePrerelease = false,
    String? proxyPrefix,
  }) async {
    final effectiveProxy = normalizeGithubProxyPrefix(proxyPrefix ?? await getProxyPrefix()) ?? '';
    final current = await getInstalledInfo();
    UpdateInfo? info;
    String source = 'github_api';

    try {
      info = await _fetchLatestViaApi(
        includePrerelease: includePrerelease,
        proxyPrefix: effectiveProxy,
      );
    } on Exception {
      info = null;
    }

    if (info == null && effectiveProxy.isNotEmpty) {
      source = 'github_proxy_redirect';
      info = await _fetchLatestViaRedirect(proxyPrefix: effectiveProxy);
    }

    if (info == null) {
      source = 'github_web_redirect';
      info = await _fetchLatestViaRedirect(proxyPrefix: '');
    }
    if (info == null) {
      throw UpdateServiceException('暂时无法获取最新版本信息，请检查网络或在页面上方切换下载代理线路后重试');
    }

    final latest = info;
    final available = isRemoteNewer(
      remoteVersionName: latest.versionName,
      remoteVersionCode: latest.versionCode,
      localVersionName: current.versionName,
      localVersionCode: current.versionCode,
    );
    return UpdateCheckResult(
      current: current,
      latest: latest,
      updateAvailable: available,
      source: source,
      proxyPrefix: effectiveProxy,
    );
  }

  Future<UpdateInfo?> _fetchLatestViaApi({
    required bool includePrerelease,
    required String proxyPrefix,
  }) async {
    final dio = _newDio();
    final resp = await dio.get<List<dynamic>>(
      'https://api.github.com/repos/$kUpdateGithubRepo/releases',
      queryParameters: {'per_page': 30},
    );
    final list = resp.data;
    if (list == null || list.isEmpty) return null;
    final picked = pickLatestAndroidRelease(list, includePrerelease: includePrerelease);
    if (picked == null) return null;
    var info = parseGithubReleaseMap(picked);
    if (info == null) return null;
    info = await _enrichWithManifest(info, proxyPrefix: proxyPrefix);
    return info;
  }

  Future<UpdateInfo?> _fetchLatestViaRedirect({required String proxyPrefix}) async {
    try {
      final dio = _newDio();
      final targetUrl = applyGithubProxy(
        'https://github.com/$kUpdateGithubRepo/releases/latest',
        proxyPrefix,
      );
      final resp = await dio.get<dynamic>(
        targetUrl,
        options: Options(
          followRedirects: false,
          validateStatus: (code) => code != null && code >= 200 && code < 400,
          responseType: ResponseType.plain,
        ),
      );
      final location = resp.headers.value(HttpHeaders.locationHeader) ?? '';
      var tag = extractAndroidTag(location);
      if (tag.isEmpty) {
        tag = extractAndroidTag(resp.realUri.toString());
      }
      if (tag.isEmpty && resp.data is String) {
        // 部分公共代理会在服务端代追 302 并直接返回 HTML，从正文兜底提取 tag
        final m = RegExp(r'releases/tag/(android-v\d+\.\d+[^"\x27\s<>?#]*)').firstMatch(resp.data as String);
        if (m != null) {
          tag = extractAndroidTag(m.group(1) ?? '');
        }
      }
      if (tag.isEmpty) return null;
      return await _enrichWithManifest(_makeTagInfo(tag), proxyPrefix: proxyPrefix);
    } on Exception {
      return null;
    }
  }

  UpdateInfo _makeTagInfo(String tag) {
    return UpdateInfo(
      tagName: tag,
      versionName: versionNameFromTag(tag),
      versionCode: 0,
      notes: '',
      apkUrl: 'https://github.com/$kUpdateGithubRepo/releases/download/$tag/app-release.apk',
      updateJsonUrl: 'https://github.com/$kUpdateGithubRepo/releases/download/$tag/update.json',
      sha256: '',
      apkSize: 0,
      publishedAt: '',
    );
  }

  Future<UpdateInfo> _enrichWithManifest(UpdateInfo base, {required String proxyPrefix}) async {
    final urls = <String>[
      applyGithubProxy(base.updateJsonUrl, proxyPrefix),
      if (proxyPrefix.isNotEmpty) base.updateJsonUrl,
    ];
    for (final url in urls) {
      try {
        final dio = _newDio();
        final resp = await dio.get<dynamic>(
          url,
          options: Options(responseType: ResponseType.plain),
        );
        final data = resp.data;
        if (data == null) continue;
        final m = _jsonMap(data);
        return mergeUpdateManifest(base, m);
      } on Exception {
        continue;
      }
    }
    // update.json 缺失（例如旧版本 Release）或网络失败时退回按 tag 解析的信息
    return base;
  }

  /// 测试某条代理线路（或直连）的连通性与延迟。
  Future<ProxyTestResult> testProxy(String proxyPrefix, {String? targetUrl}) async {
    final norm = normalizeGithubProxyPrefix(proxyPrefix);
    if (norm == null) {
      return const ProxyTestResult(ok: false, error: '代理地址格式无效');
    }
    final probeBase = (targetUrl != null && targetUrl.trim().isNotEmpty)
        ? targetUrl.trim()
        : 'https://github.com/$kUpdateGithubRepo/releases/latest';
    final url = applyGithubProxy(probeBase, norm);
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      headers: const {'User-Agent': 'csma-android-updater'},
    ));
    final sw = Stopwatch()..start();
    try {
      final resp = await dio.get<dynamic>(
        url,
        options: Options(
          followRedirects: targetUrl != null && targetUrl.trim().isNotEmpty,
          validateStatus: (code) => code != null && code >= 200 && code < 400,
          responseType: ResponseType.plain,
        ),
      );
      sw.stop();
      return ProxyTestResult(
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        statusCode: resp.statusCode,
      );
    } on DioException catch (e) {
      sw.stop();
      final code = e.response?.statusCode;
      if (e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
        return const ProxyTestResult(ok: false, error: '超时');
      }
      return ProxyTestResult(
        ok: false,
        statusCode: code,
        error: code != null ? 'HTTP $code' : '不可达',
      );
    } on Exception {
      sw.stop();
      return const ProxyTestResult(ok: false, error: '连接失败');
    }
  }

  /// 下载 APK 到应用缓存目录，完成后流式计算 SHA-256 并用原生解析 APK 预检签名。
  Future<VerifiedApk> downloadAndVerify(
    UpdateInfo info, {
    String? proxyPrefix,
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    if (!Platform.isAndroid) {
      throw UpdateServiceException('在线安装 APK 仅支持 Android 客户端');
    }
    final effectiveProxy = normalizeGithubProxyPrefix(proxyPrefix ?? await getProxyPrefix()) ?? '';
    final downloadUrl = applyGithubProxy(info.apkUrl, effectiveProxy);

    final baseDir = await getTemporaryDirectory();
    final dir = Directory('${baseDir.path}/updates');
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final safeName = 'csma-${info.versionName}-${info.versionCode}';
    final tmpPath = '${dir.path}/$safeName.part';
    final apkPath = '${dir.path}/$safeName.apk';

    // 清掉旧的同名包/半截包
    final tmpFile = File(tmpPath);
    if (tmpFile.existsSync()) tmpFile.deleteSync();
    final oldApk = File(apkPath);
    if (oldApk.existsSync()) oldApk.deleteSync();

    final dio = _newDio(receiveTimeout: const Duration(minutes: 10));
    await dio.download(
      downloadUrl,
      tmpPath,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: true,
        headers: const {'User-Agent': 'csma-android-updater'},
      ),
      onReceiveProgress: (received, total) {
        final cb = onProgress;
        if (cb != null) cb(received, total);
      },
    );

    if (!tmpFile.existsSync() || tmpFile.lengthSync() == 0) {
      throw UpdateServiceException('下载文件为空，请尝试切换其他代理线路后重试');
    }

    // SHA-256 完整性校验（有 update.json 提供的摘要时严格比对）
    final digest = await sha256.bind(tmpFile.openRead()).first;
    final hex = digest.toString().toUpperCase();
    if (!isSha256Valid(info.sha256, hex)) {
      try {
        tmpFile.deleteSync();
      } catch (_) {}
      final hint = effectiveProxy.isNotEmpty
          ? '安装包 SHA-256 校验失败，当前代理节点可能返回了异常内容或文件不完整，请切换其他代理线路重试'
          : '安装包 SHA-256 校验失败，文件可能不完整或链接被篡改，请重新下载';
      throw UpdateServiceException(hint);
    }

    tmpFile.renameSync(apkPath);

    final inspection = await inspectApkFile(apkPath);
    if (inspection.containsKey('error') && inspection['error'] != null) {
      throw UpdateServiceException(inspection['error'].toString());
    }
    if (!inspection['is_same_package']) {
      throw UpdateServiceException('下载的安装包包名不符（不是客服工作台 App），已拒绝安装');
    }

    return VerifiedApk(path: apkPath, sha256: hex, inspection: inspection);
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!Platform.isAndroid) return true;
    try {
      final r = await _channel.invokeMethod<dynamic>('canRequestPackageInstalls');
      return r == true;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return false;
    final r = await _channel.invokeMethod<dynamic>('openInstallPermissionSettings');
    return r == true;
  }

  Future<Map<String, dynamic>> inspectApkFile(String path) async {
    final raw = await _channel.invokeMethod<dynamic>('inspectApk', {'path': path});
    return _asStringMap(raw);
  }

  Future<Map<String, dynamic>> installApk(String path) async {
    final raw = await _channel.invokeMethod<dynamic>('installApk', {'path': path});
    final m = _asStringMap(raw);
    if (m['started'] != true) {
      throw UpdateServiceException((m['error'] ?? '无法启动系统安装器').toString());
    }
    return m;
  }

  Future<String> exportToDownloads(String path, String fileName) async {
    final raw = await _channel.invokeMethod<dynamic>('exportApkToDownloads', {
      'path': path,
      'fileName': fileName,
    });
    final m = _asStringMap(raw);
    if (m['ok'] != true) {
      throw UpdateServiceException((m['error'] ?? '导出失败').toString());
    }
    return (m['location'] ?? '').toString();
  }

  Future<bool> openUninstallDialog() async {
    if (!Platform.isAndroid) return false;
    final r = await _channel.invokeMethod<dynamic>('openUninstallDialog');
    return r == true;
  }
}
