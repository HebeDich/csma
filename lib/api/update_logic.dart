/// 在线升级的纯逻辑层（不依赖 Flutter 平台通道或网络，便于单元测试）。
///
/// 版本与 Release 来源：`HebeDich/csma` 的 `android-v*` 标签（如 `android-v1.3.0`），
/// 每个 Release 带 `app-release.apk` 与 `update.json`（含 version_name/version_code/sha256/apk_size）。
library;

const String kUpdateGithubRepo = 'HebeDich/csma';
const String kExpectedAndroidPackage = 'com.customservice.custom_service_app';

class SemverParts {
  final int major;
  final int minor;
  final int patch;
  final int build;

  const SemverParts(this.major, this.minor, this.patch, [this.build = 0]);
}

SemverParts? parseSemverParts(String raw) {
  var s = raw.trim();
  if (s.startsWith('android-v')) s = s.substring('android-v'.length);
  if (s.startsWith('v')) s = s.substring(1);
  if (s.isEmpty) return null;

  final plusIdx = s.indexOf('+');
  var build = 0;
  var core = s;
  if (plusIdx >= 0) {
    final b = s.substring(plusIdx + 1).trim();
    build = int.tryParse(b) ?? 0;
    core = s.substring(0, plusIdx);
  }
  // 去掉预发布后缀（如 1.3.0-rc.1 取 1.3.0 用于数值比较）
  final dashIdx = core.indexOf('-');
  if (dashIdx >= 0) core = core.substring(0, dashIdx);

  final segs = core.split('.');
  if (segs.isEmpty) return null;
  final nums = <int>[];
  for (final seg in segs) {
    final n = int.tryParse(seg.trim());
    if (n == null || n < 0) return null;
    nums.add(n);
  }
  final major = nums.isNotEmpty ? nums[0] : 0;
  final minor = nums.length > 1 ? nums[1] : 0;
  final patch = nums.length > 2 ? nums[2] : 0;
  return SemverParts(major, minor, patch, build);
}

/// 比较版本号：先比 major.minor.patch，再比 build 号。
/// 返回 >0 表示 a 更新，<0 表示 a 更旧，0 表示相等。
int compareVersions(String a, String b) {
  final pa = parseSemverParts(a) ?? const SemverParts(0, 0, 0);
  final pb = parseSemverParts(b) ?? const SemverParts(0, 0, 0);
  if (pa.major != pb.major) return pa.major.compareTo(pb.major);
  if (pa.minor != pb.minor) return pa.minor.compareTo(pb.minor);
  if (pa.patch != pb.patch) return pa.patch.compareTo(pb.patch);
  return pa.build.compareTo(pb.build);
}

/// 是否有新版本。
/// 先用语义化版本名比较；若版本名相同（例如同版本重新构建），再用 versionCode 比 build。
bool isRemoteNewer({
  required String remoteVersionName,
  required int remoteVersionCode,
  required String localVersionName,
  required int localVersionCode,
}) {
  final cmp = compareVersions(remoteVersionName, localVersionName);
  if (cmp != 0) return cmp > 0;
  if (remoteVersionCode > 0 && localVersionCode > 0 && remoteVersionCode != localVersionCode) {
    return remoteVersionCode > localVersionCode;
  }
  return false;
}

/// 从 GitHub 的 tag 名或浏览器地址里提取标签（如 android-v1.3.0）。
String extractAndroidTag(String raw) {
  final s = raw.trim();
  final idx = s.lastIndexOf('android-v');
  if (idx < 0) return '';
  var tag = s.substring(idx);
  // 截掉可能的查询串或锚点
  final q = tag.indexOf(RegExp(r'[?#]'));
  if (q >= 0) tag = tag.substring(0, q);
  if (!RegExp(r'^android-v\d+\.\d+').hasMatch(tag)) return '';
  return tag;
}

/// 版本名清洗为纯 x.y.z（用于 update.json 缺失时从 tag 提取版本名）。
String versionNameFromTag(String tag) {
  final parts = parseSemverParts(tag);
  if (parts != null) return '${parts.major}.${parts.minor}.${parts.patch}';
  var s = tag.trim();
  if (s.startsWith('android-v')) s = s.substring('android-v'.length);
  return s;
}

class UpdateInfo {
  final String tagName;
  final String versionName;
  final int versionCode;
  final String notes;
  final String apkUrl;
  final String updateJsonUrl;
  final String sha256;
  final int apkSize;
  final String publishedAt;

  const UpdateInfo({
    required this.tagName,
    required this.versionName,
    required this.versionCode,
    required this.notes,
    required this.apkUrl,
    required this.updateJsonUrl,
    required this.sha256,
    required this.apkSize,
    required this.publishedAt,
  });

  UpdateInfo withApkUrl(String url) {
    return UpdateInfo(
      tagName: tagName,
      versionName: versionName,
      versionCode: versionCode,
      notes: notes,
      apkUrl: url,
      updateJsonUrl: updateJsonUrl,
      sha256: sha256,
      apkSize: apkSize,
      publishedAt: publishedAt,
    );
  }

  UpdateInfo copyWith({
    String? versionName,
    int? versionCode,
    String? sha256,
    int? apkSize,
  }) {
    return UpdateInfo(
      tagName: tagName,
      versionName: versionName ?? this.versionName,
      versionCode: versionCode ?? this.versionCode,
      notes: notes,
      apkUrl: apkUrl,
      updateJsonUrl: updateJsonUrl,
      sha256: sha256 ?? this.sha256,
      apkSize: apkSize ?? this.apkSize,
      publishedAt: publishedAt,
    );
  }

  String get downloadPageUrl => 'https://github.com/$kUpdateGithubRepo/releases/tag/$tagName';
}

Map<String, dynamic>? _findApkAsset(List<dynamic>? assets) {
  if (assets == null) return null;
  for (final a in assets) {
    if (a is Map && a['name']?.toString() == 'app-release.apk') {
      return Map<String, dynamic>.from(a);
    }
  }
  for (final a in assets) {
    if (a is Map && (a['name']?.toString() ?? '').toLowerCase().endsWith('.apk')) {
      return Map<String, dynamic>.from(a);
    }
  }
  return null;
}

Map<String, dynamic>? _findJsonAsset(List<dynamic>? assets) {
  if (assets == null) return null;
  for (final a in assets) {
    if (a is Map && a['name']?.toString() == 'update.json') {
      return Map<String, dynamic>.from(a);
    }
  }
  return null;
}

/// 把一条 GitHub Release JSON 解析为 UpdateInfo（tag 不合法或非 android-v 时返回 null）。
UpdateInfo? parseGithubReleaseMap(Map<String, dynamic> json) {
  final tag = (json['tag_name'] ?? '').toString().trim();
  if (!tag.startsWith('android-v')) return null;
  if (parseSemverParts(tag) == null) return null;
  final assets = json['assets'] is List ? json['assets'] as List : const [];
  final apkAsset = _findApkAsset(assets);
  final apkUrl = (apkAsset?['browser_download_url']?.toString().isNotEmpty == true)
      ? apkAsset!['browser_download_url'].toString()
      : 'https://github.com/$kUpdateGithubRepo/releases/download/$tag/app-release.apk';
  final jsonAsset = _findJsonAsset(assets);
  final jsonUrl = (jsonAsset?['browser_download_url']?.toString().isNotEmpty == true)
      ? jsonAsset!['browser_download_url'].toString()
      : 'https://github.com/$kUpdateGithubRepo/releases/download/$tag/update.json';

  return UpdateInfo(
    tagName: tag,
    versionName: versionNameFromTag(tag),
    // 先用 pubspec 版本名里的 build 部分（若有），稍后 fetch update.json 覆盖为精确 versionCode
    versionCode: parseSemverParts(tag)?.build ?? 0,
    notes: (json['body'] ?? '').toString().trim(),
    apkUrl: apkUrl,
    updateJsonUrl: jsonUrl,
    sha256: '',
    apkSize: (apkAsset?['size'] is num) ? (apkAsset!['size'] as num).toInt() : 0,
    publishedAt: (json['published_at'] ?? json['created_at'] ?? '').toString(),
  );
}

/// 从 releases 列表中挑出最新版本（只认 android-v 开头、非 draft、非 prerelease）。
Map<String, dynamic>? pickLatestAndroidRelease(List<dynamic> releases, {bool includePrerelease = false}) {
  Map<String, dynamic>? best;
  String bestTag = '';
  for (final item in releases) {
    if (item is! Map) continue;
    final m = Map<String, dynamic>.from(item);
    if (m['draft'] == true) continue;
    if (!includePrerelease && m['prerelease'] == true) continue;
    final tag = (m['tag_name'] ?? '').toString();
    if (!tag.startsWith('android-v')) continue;
    if (parseSemverParts(tag) == null) continue;
    if (best == null || compareVersions(tag, bestTag) > 0) {
      best = m;
      bestTag = tag;
    }
  }
  return best;
}

/// 合并 update.json 的内容到 UpdateInfo（version_code、sha256、version_name、apk_size 以它为准）。
UpdateInfo mergeUpdateManifest(UpdateInfo base, Map<String, dynamic> manifest) {
  final vName = (manifest['version_name'] ?? '').toString().trim();
  final sha = (manifest['sha256'] ?? '').toString().trim().toLowerCase();
  final size = manifest['apk_size'];
  int code = base.versionCode;
  final rawCode = manifest['version_code'];
  if (rawCode is num) code = rawCode.toInt();
  else if (rawCode != null) code = int.tryParse(rawCode.toString()) ?? code;

  int apkSize = base.apkSize;
  if (size is num) {
    apkSize = size.toInt();
  } else if (size != null) {
    apkSize = int.tryParse(size.toString()) ?? apkSize;
  }

  // 可选镜像下载地址：若 update.json 提供了 apk_url（例如国内加速 CDN），优先用它下载
  final mirror = (manifest['apk_url'] ?? '').toString().trim();
  if (mirror.startsWith('https://') || mirror.startsWith('http://')) {
    return base.copyWith(
      versionName: vName.isNotEmpty ? vName : base.versionName,
      versionCode: code,
      sha256: sha,
      apkSize: apkSize,
    ).withApkUrl(mirror);
  }

  // tag 里的版本名（如 1.3.0）优先级与 manifest version_name 对齐
  final effectiveName = vName.isNotEmpty ? vName : base.versionName;
  return base.copyWith(
    versionName: effectiveName,
    versionCode: code,
    sha256: sha,
    apkSize: apkSize,
  );
}

bool isSha256Valid(String expected, String actual) {
  if (expected.trim().isEmpty) return true; // 没有提供摘要时不拦截（兼容旧 Release）
  return expected.trim().toLowerCase() == actual.trim().toLowerCase();
}
