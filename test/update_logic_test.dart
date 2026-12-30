import 'package:flutter_test/flutter_test.dart';

import 'package:custom_service_app/api/update_logic.dart';

void main() {
  group('在线升级版本解析与比较', () {
    test('parseSemverParts 兼容 android-v / v 前缀与 +build 号', () {
      final a = parseSemverParts('android-v1.3.0')!;
      expect(a.major, 1);
      expect(a.minor, 3);
      expect(a.patch, 0);

      final b = parseSemverParts('1.2.0+3')!;
      expect(b.major, 1);
      expect(b.minor, 2);
      expect(b.patch, 0);
      expect(b.build, 3);

      expect(parseSemverParts('not-a-version'), isNull);
    });

    test('compareVersions 比较 patch 与 build 号', () {
      expect(compareVersions('android-v1.3.0', '1.2.0') > 0, isTrue);
      expect(compareVersions('1.3.0', 'android-v1.3.0') == 0, isTrue);
      expect(compareVersions('1.3.0+5', '1.3.0+4') > 0, isTrue);
      expect(compareVersions('android-v1.10.0', 'android-v1.9.9') > 0, isTrue);
    });

    test('isRemoteNewer 综合判断语义化版本与 versionCode', () {
      // 1.3.0 比 1.2.0 新
      expect(
        isRemoteNewer(remoteVersionName: '1.3.0', remoteVersionCode: 4, localVersionName: '1.2.0', localVersionCode: 3),
        isTrue,
      );
      // 同版本名但远端 versionCode 更大 → 有新版（同版本重打包场景）
      expect(
        isRemoteNewer(remoteVersionName: '1.3.0', remoteVersionCode: 5, localVersionName: '1.3.0', localVersionCode: 4),
        isTrue,
      );
      // 远端更旧
      expect(
        isRemoteNewer(remoteVersionName: '1.1.0', remoteVersionCode: 2, localVersionName: '1.3.0', localVersionCode: 4),
        isFalse,
      );
      // 已是最新
      expect(
        isRemoteNewer(remoteVersionName: '1.3.0', remoteVersionCode: 4, localVersionName: '1.3.0', localVersionCode: 4),
        isFalse,
      );
    });

    test('pickLatestAndroidRelease 只取 android-v 且非草稿/预发布中最大的版本', () {
      final releases = [
        {'tag_name': 'v9.0.0', 'draft': false, 'prerelease': false}, // 忽略非 android-v 标签
        {'tag_name': 'android-v1.0.0', 'draft': false, 'prerelease': false},
        {'tag_name': 'android-v1.5.0-beta', 'draft': false, 'prerelease': true},
        {'tag_name': 'android-v1.3.0', 'draft': false, 'prerelease': false},
        {'tag_name': 'android-v1.4.0', 'draft': true, 'prerelease': false},
      ];
      final picked = pickLatestAndroidRelease(releases);
      expect(picked, isNotNull);
      expect(picked!['tag_name'], 'android-v1.3.0');

      final withPre = pickLatestAndroidRelease(releases, includePrerelease: true);
      expect(withPre!['tag_name'], 'android-v1.5.0-beta');
    });

    test('extractAndroidTag 从重定向 URL 提取标签', () {
      expect(
        extractAndroidTag('https://github.com/HebeDich/csma/releases/tag/android-v1.3.0'),
        'android-v1.3.0',
      );
      expect(extractAndroidTag('https://github.com/HebeDich/csma/releases'), '');
      expect(versionNameFromTag('android-v1.3.0'), '1.3.0');
    });

    test('mergeUpdateManifest 以 update.json 的 version_code / sha256 为准', () {
      final base = parseGithubReleaseMap({
        'tag_name': 'android-v1.3.0',
        'body': '发布说明',
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://github.com/HebeDich/csma/releases/download/android-v1.3.0/app-release.apk',
            'size': 96000000,
          },
          {
            'name': 'update.json',
            'browser_download_url': 'https://github.com/HebeDich/csma/releases/download/android-v1.3.0/update.json',
          },
        ],
      })!;
      expect(base.apkSize, 96000000);
      expect(base.sha256, '');

      final merged = mergeUpdateManifest(base, {
        'version_name': '1.3.0',
        'version_code': 4,
        'sha256': 'ABCDEF123456',
        'apk_size': 96000123,
      });
      expect(merged.versionName, '1.3.0');
      expect(merged.versionCode, 4);
      expect(merged.sha256, 'abcdef123456');
      expect(merged.apkSize, 96000123);
      expect(isSha256Valid(merged.sha256, 'abcdef123456'), isTrue);
      expect(isSha256Valid(merged.sha256, 'deadbeef'), isFalse);
      expect(isSha256Valid('', 'anything'), isTrue);

      final mirrored = mergeUpdateManifest(merged, {'apk_url': 'https://cdn.example.com/csma-latest.apk'});
      expect(mirrored.apkUrl, 'https://cdn.example.com/csma-latest.apk');
      expect(merged.apkUrl.contains('github.com'), isTrue);
    });
  });
}
