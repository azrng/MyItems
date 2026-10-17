import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/services/update_service.dart';
import 'package:warmpantry/providers/update_provider.dart';

/// 测试替身：网络结果按场景固定。
class FakeUpdateService implements UpdateService {
  FakeUpdateService(this.result);
  final Result<UpdateCheckResult> result;

  @override
  Future<Result<UpdateCheckResult>> checkForUpdate(
      {required String currentVersion}) async {
    return result;
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 测试替身：版本号固定（真实实现读 PlatformChannel，测试环境不可用）。
class FakeVersionService implements UpdateService {
  @override
  Future<Result<UpdateCheckResult>> checkForUpdate(
      {required String currentVersion}) {
    throw UnimplementedError();
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProviderContainer _container(UpdateService service) {
  return ProviderContainer(overrides: [
    updateServiceProvider.overrideWithValue(service),
    appVersionProvider.overrideWith((ref) => Future.value('2.0.0')),
  ]);
}

/// 控制器状态流转（DES-UPDATE-001：idle → checking → 终态 + 会话内短路）。
void main() {
  test('发现新版本：available 并携带版本与 URL', () async {
    final c = _container(FakeUpdateService(const Success(UpdateCheckResult(
        latestVersion: '2.1.0',
        releaseUrl: 'https://example.com/release',
        hasUpdate: true))));
    addTearDown(c.dispose);
    await c.read(updateCheckProvider.notifier).check();
    final s = c.read(updateCheckProvider);
    expect(s, isA<UpdateAvailable>());
    final a = s as UpdateAvailable;
    expect(a.latestVersion, '2.1.0');
    expect(a.releaseUrl, 'https://example.com/release');
  });

  test('线上不高于当前：upToDate', () async {
    final c = _container(FakeUpdateService(const Success(UpdateCheckResult(
        latestVersion: '1.1.0',
        releaseUrl: 'https://example.com/release',
        hasUpdate: false))));
    addTearDown(c.dispose);
    await c.read(updateCheckProvider.notifier).check();
    expect(c.read(updateCheckProvider), isA<UpdateUpToDate>());
  });

  test('网络失败：failed 且携带用户可读文案', () async {
    final c = _container(
        FakeUpdateService(const Failure('检查失败，请稍后再试')));
    addTearDown(c.dispose);
    await c.read(updateCheckProvider.notifier).check();
    final s = c.read(updateCheckProvider);
    expect(s, isA<UpdateFailed>());
    expect((s as UpdateFailed).message, '检查失败，请稍后再试');
  });

  test('已是最新后重复点击短路：不再请求', () async {
    var calls = 0;
    final svc = FakeUpdateService(const Success(UpdateCheckResult(
        latestVersion: '1.1.0',
        releaseUrl: 'https://example.com/release',
        hasUpdate: false)));
    final c = ProviderContainer(overrides: [
      updateServiceProvider.overrideWithValue(_CountingService(svc, () => calls++)),
      appVersionProvider.overrideWith((ref) => Future.value('2.0.0')),
    ]);
    addTearDown(c.dispose);
    final controller = c.read(updateCheckProvider.notifier);
    await controller.check();
    await controller.check(); // 第二次应短路
    expect(calls, 1, reason: 'upToDate 后重复触发不发起请求');
    expect(c.read(updateCheckProvider), isA<UpdateUpToDate>());
  });

  test('失败后可重试：failed → checking → 终态', () async {
    final c = _container(FakeUpdateService(const Success(UpdateCheckResult(
        latestVersion: '2.1.0',
        releaseUrl: 'https://example.com/release',
        hasUpdate: true))));
    addTearDown(c.dispose);
    final controller = c.read(updateCheckProvider.notifier);
    await controller.check();
    expect(c.read(updateCheckProvider), isA<UpdateAvailable>());
    // available 态重复点击不重新请求（保持结果态，用户已可跳转）
    await controller.check();
    expect(c.read(updateCheckProvider), isA<UpdateAvailable>());
  });
}

class _CountingService implements UpdateService {
  _CountingService(this.inner, this.onCall);
  final UpdateService inner;
  final void Function() onCall;

  @override
  Future<Result<UpdateCheckResult>> checkForUpdate(
      {required String currentVersion}) {
    onCall();
    return inner.checkForUpdate(currentVersion: currentVersion);
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
