import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/utils/result.dart';

/// 检查更新结果（REQ-UPDATE-001）。
class UpdateCheckResult {
  /// 最新版本号（tag 解析出的 semver 三段，如 2.0.7）。
  final String latestVersion;

  /// Release 页地址（浏览器打开，用户手动下载 APK）。
  final String releaseUrl;

  /// 线上版本是否高于本地版本。
  final bool hasUpdate;

  const UpdateCheckResult({
    required this.latestVersion,
    required this.releaseUrl,
    required this.hasUpdate,
  });
}

/// GitHub Release 检查更新服务（DES-UPDATE-001 / CON-UPDATE-001）。
/// 仅承载协议与解析；tag 解析 / 版本比较 / JSON 解析为公开静态纯函数，
/// 便于单测；网络部分测试用子类替换 fetchLatest。
class UpdateService {
  /// 仓库（公开，匿名可访问）。
  static const repoOwner = 'azrng';
  static const repoName = 'MyItems';

  /// Release 页兜底地址（检查结果缺失 URL 时使用）。
  static const releasesPageUrl =
      'https://github.com/$repoOwner/$repoName/releases/latest';

  static const _timeout = Duration(seconds: 10);

  final HttpClient _http = HttpClient()..connectionTimeout = _timeout;

  void close() => _http.close();

  /// 查询最新正式 Release 并与 [currentVersion] 比较。
  /// 失败 message 直接面向用户（统一 Result 包装）。
  Future<Result<UpdateCheckResult>> checkForUpdate({
    required String currentVersion,
  }) async {
    try {
      final uri = Uri.https('api.github.com', '/repos/$repoOwner/$repoName/releases/latest');
      final req = await _http.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(_timeout);
      if (res.statusCode != 200) {
        await res.drain<void>();
        // 404 = 尚无任何正式 Release；其余（限流/服务端）同样按检查失败收敛
        return Failure('检查失败，请稍后再试');
      }
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final release = parseReleaseJson(body);
      if (release == null) {
        return const Failure('检查失败，请稍后再试');
      }
      final latest = parseTagVersion(release.tag) ?? '';
      if (latest.isEmpty) {
        return const Failure('检查失败，请稍后再试');
      }
      return Success(UpdateCheckResult(
        latestVersion: latest,
        releaseUrl: release.url,
        hasUpdate: compareVersions(latest, currentVersion) > 0,
      ));
    } on TimeoutException {
      return const Failure('检查超时，请稍后再试');
    } on SocketException {
      return const Failure('网络不可用，请检查网络后重试');
    } catch (_) {
      return const Failure('检查失败，请稍后再试');
    }
  }

  /// Release 解析产物（私有记录类，公开字段供纯函数衔接）。
  static ({String tag, String url, List<String> apkUrls})? parseReleaseJson(
      String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      final tag = json['tag_name'];
      final url = json['html_url'];
      if (tag is! String || url is! String) return null;
      final assets = json['assets'];
      final apkUrls = <String>[];
      if (assets is List) {
        for (final a in assets) {
          if (a is Map<String, dynamic>) {
            final name = a['name'];
            final dl = a['browser_download_url'];
            if (name is String && dl is String && name.toLowerCase().endsWith('.apk')) {
              apkUrls.add(dl);
            }
          }
        }
      }
      return (tag: tag, url: url, apkUrls: apkUrls);
    } catch (_) {
      return null;
    }
  }

  /// tag → 版本号：取 `v` 前缀后、首个 `-` 前的 semver 三段。
  /// 兼容新旧 CI 格式（`v1.1.0-build-…` / `v2.0.7-build-…`）与裸 semver。
  static String? parseTagVersion(String tag) {
    var s = tag.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final dash = s.indexOf('-');
    if (dash >= 0) s = s.substring(0, dash);
    final parts = s.split('.');
    if (parts.length != 3) return null;
    if (parts.any((p) => p.isEmpty || int.tryParse(p) == null)) return null;
    return s;
  }

  /// semver 比较（与 Changelog 同口径：x*10000+y*100+z）。
  /// 返回 >0 / 0 / <0；非法段按 0 处理。
  static int compareVersions(String a, String b) {
    int parse(String v) {
      final parts = v.split('.');
      final x = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
      final y = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
      final z = int.tryParse(parts.length > 2 ? parts[2] : '') ?? 0;
      return x * 10000 + y * 100 + z;
    }

    return parse(a) - parse(b);
  }
}
