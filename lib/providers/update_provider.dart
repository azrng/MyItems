import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/utils/result.dart';
import '../data/services/update_service.dart';

/// 当前安装版本（pubspec version，CI 以 --build-name 注入；App 只读）。
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
});

/// 检查更新状态机（DES-UPDATE-001）：
/// idle → checking → upToDate / failed / available。
sealed class UpdateCheckState {
  const UpdateCheckState();
}

class UpdateIdle extends UpdateCheckState {
  const UpdateIdle();
}

class UpdateChecking extends UpdateCheckState {
  const UpdateChecking();
}

/// 已是最新（会话内缓存，重复点击短路）。
class UpdateUpToDate extends UpdateCheckState {
  const UpdateUpToDate();
}

class UpdateFailed extends UpdateCheckState {
  final String message;
  const UpdateFailed(this.message);
}

/// 发现新版本：显示版本号与跳转按钮。
class UpdateAvailable extends UpdateCheckState {
  final String latestVersion;
  final String releaseUrl;
  const UpdateAvailable({required this.latestVersion, required this.releaseUrl});
}

final updateServiceProvider = Provider<UpdateService>((ref) {
  final service = UpdateService();
  ref.onDispose(service.close);
  return service;
});

final updateCheckProvider =
    NotifierProvider<UpdateController, UpdateCheckState>(
        UpdateController.new);

class UpdateController extends Notifier<UpdateCheckState> {
  @override
  UpdateCheckState build() => const UpdateIdle();

  /// 手动触发检查；失败不抛异常，状态机收敛为 failed（UI 显示重试）。
  Future<void> check() async {
    // 会话内已确认最新：短路，不重复请求（REQ 流程 3）
    if (state is UpdateChecking || state is UpdateUpToDate) return;
    state = const UpdateChecking();
    final current = await ref.read(appVersionProvider.future);
    final Result<UpdateCheckResult> result = await ref
        .read(updateServiceProvider)
        .checkForUpdate(currentVersion: current);
    if (!result.isFailure) {
      final r = result.dataOrNull!;
      if (r.hasUpdate) {
        state = UpdateAvailable(
            latestVersion: r.latestVersion, releaseUrl: r.releaseUrl);
        return;
      }
      state = const UpdateUpToDate();
      return;
    }
    state = UpdateFailed(result.errorMessage ?? '检查失败，请稍后再试');
  }
}
