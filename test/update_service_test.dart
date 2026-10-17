import 'package:flutter_test/flutter_test.dart';

import 'package:warmpantry/data/services/update_service.dart';

/// 检查更新纯函数单测（DES-UPDATE-001 验证方式）。
void main() {
  group('parseTagVersion', () {
    test('新 CI 格式：v2.0.7-build-时间戳-sha', () {
      expect(
          UpdateService.parseTagVersion('v2.0.7-build-20260515-085112-11d0d3b'),
          '2.0.7');
    });

    test('旧格式：v1.1.0-build-…（线上现存 Release）', () {
      expect(
          UpdateService.parseTagVersion('v1.1.0-build-20260515-085112-11d0d3b'),
          '1.1.0');
    });

    test('裸 semver 与大写 V 前缀', () {
      expect(UpdateService.parseTagVersion('2.0.0'), '2.0.0');
      expect(UpdateService.parseTagVersion('V3.1.4'), '3.1.4');
    });

    test('非法输入返回 null：缺段 / 非数字 / 空', () {
      expect(UpdateService.parseTagVersion('v2.0'), isNull);
      expect(UpdateService.parseTagVersion('v2.0.x-build'), isNull);
      expect(UpdateService.parseTagVersion(''), isNull);
      expect(UpdateService.parseTagVersion('release-2026'), isNull);
    });
  });

  group('compareVersions', () {
    test('相等 / 高于 / 低于', () {
      expect(UpdateService.compareVersions('2.0.0', '2.0.0'), 0);
      expect(UpdateService.compareVersions('2.0.1', '2.0.0') > 0, isTrue);
      expect(UpdateService.compareVersions('2.0.0', '2.1.0') < 0, isTrue);
      expect(UpdateService.compareVersions('1.1.0', '2.0.0') < 0, isTrue);
      expect(UpdateService.compareVersions('3.0.0', '2.99.99') > 0, isTrue);
    });
  });

  group('parseReleaseJson', () {
    const body = '''
{
  "tag_name": "v2.0.7-build-20260515-085112-11d0d3b",
  "html_url": "https://github.com/azrng/MyItems/releases/tag/v2.0.7-build-20260515-085112-11d0d3b",
  "assets": [
    {"name": "MyItems-2.0.7-20260515.apk",
     "browser_download_url": "https://github.com/azrng/MyItems/releases/download/v2.0.7-build-20260515-085112-11d0d3b/MyItems-2.0.7-20260515.apk"},
    {"name": "source.zip", "browser_download_url": "https://example.com/source.zip"}
  ],
  "draft": false,
  "prerelease": false
}
''';

    test('解析 tag / url / 仅 APK 资产', () {
      final r = UpdateService.parseReleaseJson(body);
      expect(r, isNotNull);
      expect(r!.tag, 'v2.0.7-build-20260515-085112-11d0d3b');
      expect(r.url,
          'https://github.com/azrng/MyItems/releases/tag/v2.0.7-build-20260515-085112-11d0d3b');
      expect(r.apkUrls.length, 1, reason: '非 APK 资产不计入');
      expect(r.apkUrls.first, endsWith('.apk'));
    });

    test('无 assets 字段不阻断（仍取 tag 与 url）', () {
      final r = UpdateService.parseReleaseJson(
          '{"tag_name":"v1.0.0","html_url":"https://x/y"}');
      expect(r, isNotNull);
      expect(r!.apkUrls, isEmpty);
    });

    test('坏 JSON / 缺关键字段返回 null', () {
      expect(UpdateService.parseReleaseJson('not-json<<<'), isNull);
      expect(UpdateService.parseReleaseJson('{"assets":[]}'), isNull);
      expect(UpdateService.parseReleaseJson('[1,2]'), isNull);
    });
  });
}
