import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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

/// 检查结果。
class UpdateCheckResult {
  final InstalledAppInfo current;
  final UpdateInfo? latest;
  final bool updateAvailable;
  final String source;

  const UpdateCheckResult({
    required this.current,
    required this.latest,
    required this.updateAvailable,
    required this.source,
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

  Future<InstalledAppInfo> getInstalledInfo() async {
    if (!Platform.isAndroid) {
      return const InstalledAppInfo(
        packageName: kExpectedAndroidPackage,
        versionName: '1.3.1',
        versionCode: 5,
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
        versionName: '1.3.1',
        versionCode: 5,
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
  ///   自动回退抓取 `releases/latest` 的 302 Location（普通网页请求，不占 API 配额）。
  Future<UpdateCheckResult> checkForUpdate({bool includePrerelease = false}) async {
    final current = await getInstalledInfo();
    UpdateInfo? info;
    String source = 'github_api';

    try {
      info = await _fetchLatestViaApi(includePrerelease: includePrerelease);
    } on Exception {
      info = null;
    }

    if (info == null) {
      source = 'github_web_redirect';
      info = await _fetchLatestViaRedirect();
    }
    if (info == null) {
      throw UpdateServiceException('暂时无法获取最新版本信息，请检查网络后重试');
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
    );
  }

  Future<UpdateInfo?> _fetchLatestViaApi({required bool includePrerelease}) async {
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
    info = await _enrichWithManifest(info);
    return info;
  }

  Future<UpdateInfo?> _fetchLatestViaRedirect() async {
    final dio = _newDio();
    final resp = await dio.get<dynamic>(
      'https://github.com/$kUpdateGithubRepo/releases/latest',
      options: Options(
        followRedirects: false,
        validateStatus: (code) => code != null && code >= 200 && code < 400,
        responseType: ResponseType.plain,
      ),
    );
    final location = resp.headers.value(HttpHeaders.locationHeader) ?? '';
    final tag = extractAndroidTag(location);
    if (tag.isEmpty) {
      // 万一最新 Release 页面直接返回 200（github.com/<owner>/<repo>/releases/tag/...），
      // 则尝试请求最终响应 URL 兜底。
      final finalUrl = resp.realUri.toString();
      final tag2 = extractAndroidTag(finalUrl);
      if (tag2.isEmpty) return null;
      return _enrichWithManifest(_makeTagInfo(tag2));
    }
    return _enrichWithManifest(_makeTagInfo(tag));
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

  Future<UpdateInfo> _enrichWithManifest(UpdateInfo base) async {
    try {
      final dio = _newDio();
      final resp = await dio.get<dynamic>(
        base.updateJsonUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final data = resp.data;
      if (data == null) return base;
      final m = _jsonMap(data);
      return mergeUpdateManifest(base, m);
    } on Exception {
      // update.json 缺失（例如旧版本 Release）时退回按 tag 解析的信息
      return base;
    }
  }

  /// 下载 APK 到应用缓存目录，完成后流式计算 SHA-256 并用原生解析 APK 预检签名。
  Future<VerifiedApk> downloadAndVerify(
    UpdateInfo info, {
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    if (!Platform.isAndroid) {
      throw UpdateServiceException('在线安装 APK 仅支持 Android 客户端');
    }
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
      info.apkUrl,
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
      throw UpdateServiceException('下载文件为空，请重试');
    }

    // SHA-256 完整性校验（有 update.json 提供的摘要时严格比对）
    final digest = await sha256.bind(tmpFile.openRead()).first;
    final hex = digest.toString().toUpperCase();
    if (!isSha256Valid(info.sha256, hex)) {
      try {
        tmpFile.deleteSync();
      } catch (_) {}
      throw UpdateServiceException('安装包 SHA-256 校验失败，文件可能不完整或链接被篡改，请重新下载');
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
