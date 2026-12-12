import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:drift/drift.dart' hide Batch, Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/formatters.dart';
import '../core/utils/haptics.dart';
import '../core/utils/result.dart';
import '../data/database/app_database.dart';
import '../data/repositories/inventory_repository.dart';
import '../data/services/inventory_service.dart';
import '../data/services/backup_service.dart';
import '../data/services/sync_service.dart';
import '../data/services/webdav_client.dart';
import 'core_providers.dart';
import 'inventory_providers.dart';
import 'settings_provider.dart';

/// 命令编排层：UI → Actions → Service，成功后统一挂后置钩子
/// （触感反馈 / 防抖自动备份 / 重挂通知 / 刷新派生状态）。
class InventoryActions {
  final Ref _ref;
  Timer? _backupDebounce;
  Future<void> _remindersPending = Future.value();
  final _deleteTimers = <String, Timer>{};

  InventoryActions(this._ref) {
    _ref.onDispose(() {
      _backupDebounce?.cancel();
      for (final timer in _deleteTimers.values) {
        timer.cancel();
      }
      _deleteTimers.clear();
    });
  }

  InventoryService get _svc =>
      InventoryService(_ref.read(inventoryRepositoryProvider));
  BackupService get _backup => _ref.read(backupServiceProvider);
  CloudSyncService get _cloudSync => _ref.read(cloudSyncServiceProvider);
  SettingsController get _settings => _ref.read(settingsProvider.notifier);

  Future<Result<T>> _afterChange<T>(Future<Result<T>> action,
      {bool haptic = true}) async {
    final result = await action;
    if (result is Success<T>) {
      if (haptic) Haptics.success();
      _onDataChanged();
    }
    return result;
  }

  /// 数据变更后置钩子：30 秒防抖备份 + 重挂摘要通知。
  void _onDataChanged() {
    _backupDebounce?.cancel();
    _backupDebounce = Timer(UndoWindows.backupDebounce, () {
      _runAutoBackup();
    });
    if (_ref.read(settingsProvider).dailySummaryEnabled) {
      unawaited(rescheduleReminderSummaries());
    }
  }

  Future<void> _runAutoBackup() async {
    final s = _ref.read(settingsProvider);
    if (!s.autoBackupEnabled) return;
    final ok = await _backup.exportBackupSafely(kind: 'auto');
    await _settings.refreshBackupStatus();
    if (!ok) return;
    // 备份后孤儿扫描：先备份后清理，顺序不可反（§4.10）
    await _sweepOrphanImages();
    await _autoCloudPush();
  }

  /// 坚果云跟随推送：用户开启「自动备份同时推送云端」后，
  /// 本地自动备份成功的同时上传一份到云端；失败只记状态，不打断本地链路。
  Future<void> _autoCloudPush() async {
    final s = _ref.read(settingsProvider);
    if (!s.cloudSyncAutoPush) return;
    await pushCloudBackup();
  }

  Future<void> _sweepOrphanImages() async {
    final repo = _ref.read(inventoryRepositoryProvider);
    final images = _ref.read(imageServiceProvider);
    await repo.transaction(() async {
      await images.removeOrphans(await _referencedImages(repo));
    });
  }

  Future<Set<String>> _referencedImages(InventoryRepository repo) async {
    final batches = await repo.watchBatches().first;
    final names = batches.map((b) => b.imagePath).whereType<String>().toSet();
    final raw = await repo.getSetting(SettingKeys.draft);
    if (raw != null && raw.isNotEmpty) {
      try {
        final draft = jsonDecode(raw);
        if (draft is Map && draft['imageName'] is String) {
          names.add(draft['imageName'] as String);
        }
      } on FormatException {
        // 损坏的旧草稿没有可恢复的照片引用。
      }
    }
    return names;
  }

  /// 时区/时钟变化时重挂每日摘要（timezone-change 惯例）。
  /// App 冷启（notification init 后）与 resume 都会走这里。
  Future<void> handleClockShiftIfNeeded() {
    final notifications = _ref.read(notificationServiceProvider);
    return notifications.handleClockShift(
      reschedule: rescheduleReminderSummaries,
      readWriteSettings:
          (Map<String, String> Function(Map<String, String>) fn) async {
        final repo = _ref.read(inventoryRepositoryProvider);
        return repo.transaction(() async {
          final current = await repo.getAllSettings();
          final next = fn(current);
          final changed = Map.fromEntries(
              next.entries.where((entry) => current[entry.key] != entry.value));
          if (changed.isNotEmpty) await repo.setSettings(changed);
          return next;
        });
      },
    );
  }

  /// 将挂钟与取消顺序执行，避免较早的挂钟覆盖之后的库存或开关变更。
  Future<bool> rescheduleReminderSummaries() {
    final s = _ref.read(settingsProvider);
    final notifications = _ref.read(notificationServiceProvider);
    final repo = _ref.read(inventoryRepositoryProvider);
    final run = _remindersPending.then((_) async {
      if (!s.dailySummaryEnabled) return notifications.cancelAll();
      // 冷启动或刚完成写入时，页面订阅可能尚未收到变更。一次读取已提交的快照。
      final snapshot = await repo.transaction(() async => (
            items: await repo.watchItems().first,
            batches: await repo.watchBatches().first,
            logs: await repo.watchLogs().first,
          ));
      await notifications.rescheduleSummaries(
        hour: s.summaryHour,
        minute: s.summaryMinute,
        items: snapshot.items,
        batches: snapshot.batches,
        recentLogs: snapshot.logs,
        warningDays: s.expiryWarningDays,
      );
    });
    final outcome =
        run.then((_) => true, onError: (Object error, StackTrace stack) {
      developer.log('摘要提醒更新失败',
          name: 'InventoryActions', error: error, stackTrace: stack);
      return false;
    });
    _remindersPending = outcome.then((_) {});
    return outcome;
  }

  /// 启动钩子：冷启动清扫待删残留、每日首次启动补备份、重挂通知。
  Future<void> onAppStart() async {
    await _svc.purgePendingDeletes();
    _ref.invalidate(pendingDeletesProvider);
    final s = _ref.read(settingsProvider);
    await rescheduleReminderSummaries();
    if (s.onboardingDone && s.autoBackupEnabled) {
      final backed = await _backup.autoBackupIfNeeded();
      // 每日首次补备份的这一次同样跟随云端推送
      if (backed) await _autoCloudPush();
    }
  }

  // ============ 录入 / 编辑 ============

  Future<Result<Item>> saveIntake({
    String? existingItemId,
    required String name,
    String? spec,
    required String categoryId,
    String? icon,
    required bool isConsumable,
    required bool reminderEnabled,
    required String locationId,
    required double quantity,
    required String unit,
    DateTime? expiryDate,
    double? purchasePrice,
    DateTime? purchaseDate,
    String? notes,
    String? pickedImagePath,
    String? source,
  }) async {
    final repo = _ref.read(inventoryRepositoryProvider);
    final svc = _svc;
    final images = _ref.read(imageServiceProvider);
    final Result<Item> result;
    try {
      // 照片引用、物品、批次和流水一起提交，写入失败后可直接重试。
      result = await repo.transaction(() async {
        final imageName = await images.importPicked(pickedImagePath);
        return svc.saveIntake(
          existingItemId: existingItemId,
          name: name,
          spec: spec,
          categoryId: categoryId,
          icon: icon,
          isConsumable: isConsumable,
          reminderEnabled: reminderEnabled,
          locationId: locationId,
          quantity: quantity,
          unit: unit,
          expiryDate: expiryDate,
          purchasePrice: purchasePrice,
          purchaseDate: purchaseDate,
          notes: notes,
          imagePath: imageName,
          source: source,
        );
      });
    } catch (error, stack) {
      developer.log('入库写入失败', error: error, stackTrace: stack);
      return const Failure('入库失败，请重试');
    }
    if (result is Success<Item>) {
      _settings.reflectLastUsedUnit(unit);
      Haptics.success();
      _onDataChanged();
    }
    return result;
  }

  Future<List<Item>> findSameName(String name) => _svc.findSameName(name);

  /// 编辑保存（§4.7）：从批次卡进入时只更新指定批次。
  Future<Result<void>> saveEdits({
    required String itemId,
    required String batchId,
    bool batchOnly = false,
    required String name,
    String? spec,
    required String categoryId,
    String? icon,
    required bool isConsumable,
    required bool reminderEnabled,
    String? locationId,
    DateTime? expiryDate,
    double? purchasePrice,
    DateTime? purchaseDate,
    String? notes,
    String? pickedImagePath,
  }) async {
    final repo = _ref.read(inventoryRepositoryProvider);
    final svc = _svc;
    final images =
        pickedImagePath == null ? null : _ref.read(imageServiceProvider);
    String? previousName;
    String? importedName;
    Result<void> result;
    try {
      result = await repo.transaction(() async {
        final batch = await repo.getBatch(batchId);
        if (batch == null || batch.itemId != itemId) {
          return const Failure<void>('原批次已不存在，请重新打开物品');
        }
        if (images != null) {
          previousName = batch.imagePath;
          importedName = await images.importPicked(pickedImagePath);
        }
        return svc.saveEdits(
          itemId: itemId,
          batchId: batchId,
          batchOnly: batchOnly,
          name: name,
          spec: spec,
          categoryId: categoryId,
          icon: icon,
          isConsumable: isConsumable,
          reminderEnabled: reminderEnabled,
          locationId: locationId,
          expiryDate: expiryDate,
          purchasePrice: purchasePrice,
          purchaseDate: purchaseDate,
          notes: notes,
          imagePath: importedName,
        );
      });
    } catch (error, stack) {
      developer.log('编辑物品写入失败', error: error, stackTrace: stack);
      result = const Failure('保存失败，请重试');
    }
    // 等事务结束才清理：失败清新图，成功清旧图；历史备份中的批次和草稿可能共用同一照片。
    final discard = result.isFailure ? importedName : previousName;
    if (images != null && discard != null) {
      try {
        await repo.transaction(() async {
          if ((await _referencedImages(repo)).contains(discard)) return;
          final file = images.resolve(discard);
          if (file != null && await file.exists()) await file.delete();
        });
      } catch (error, stack) {
        developer.log('旧照片暂留，待备份后清理', error: error, stackTrace: stack);
      }
    }
    if (result is Success<void>) {
      Haptics.success();
      _onDataChanged();
    }
    return result;
  }

  // ============ 消耗 / 归档 ============

  /// 返回 (流水 id, 实际扣减量)——流水 id 供 5 秒撤销，扣减量供 toast 文案。
  Future<Result<({String? logId, double qty})?>> consume({
    required String itemId,
    required double quantity,
    required String source,
    String? note,
    String? unit,
    String? batchId,
  }) async {
    final result = await _afterChange(_svc.consumeFifo(
      itemId: itemId,
      quantity: quantity,
      source: source,
      note: note,
      unit: unit,
      batchId: batchId,
    ));
    // Failure 必须原样透传：包成 Success(null) 会丢 errorMessage，UI 只能笼统报错
    if (result.isFailure) {
      return Failure(result.errorMessage ?? '消耗失败');
    }
    final data = result.dataOrNull;
    if (data == null) return const Success(null);
    final qty = data.deductions.fold<double>(0, (s, d) => s + d.amount);
    return Success((logId: data.logId, qty: qty));
  }

  Future<Result<void>> undoConsume(String logId) =>
      _afterChange(_svc.undoConsume(logId), haptic: false);

  /// 「✓ 用完」二次确认后归档，返回告别语陪伴天数。
  Future<Result<int>> finishItem(String itemId) =>
      _afterChange(_svc.finishAndArchive(itemId: itemId));

  // ============ 批次级操作 ============

  /// 批次级「✓完」：仅清零该批次，全部批次耗尽才自动归档。
  Future<Result<({String? logId, double qty})>> finishBatch(String batchId) =>
      _afterChange(_svc.finishBatch(batchId: batchId));

  /// 删除指定批次（流水留痕，物品耗尽自动归档）。
  Future<Result<void>> deleteBatch(String batchId) =>
      _afterChange(_svc.deleteBatch(batchId: batchId));

  Future<Result<void>> adjustRemaining(
          String batchId, double value, String? reason) =>
      _afterChange(_svc.adjustRemaining(
          batchId: batchId, newValue: value, reason: reason));

  Future<Result<void>> openBatch(
          String batchId, DateTime openedAt, int? shelfDays) =>
      _afterChange(_svc.openBatch(
          batchId: batchId, openedAt: openedAt, shelfLifeDays: shelfDays));

  Future<Result<void>> cancelOpen(String batchId) =>
      _afterChange(_svc.cancelOpen(batchId));

  Future<Result<void>> updateOpenInfo(
          String batchId, DateTime openedAt, int? shelfDays) =>
      _afterChange(_svc.updateOpenInfo(
          batchId: batchId, openedAt: openedAt, shelfLifeDays: shelfDays));

  Future<Result<void>> moveBatch(String batchId, String? locationId) =>
      _afterChange(_svc.moveBatch(batchId: batchId, locationId: locationId));

  /// 批量操作（§4.8，本身可逆不设撤销）。
  Future<void> changeCategory(String itemId, String categoryId) async {
    await _svc.changeCategory(itemId, categoryId);
    _onDataChanged();
  }

  Future<void> moveAllBatches(String itemId, String locationId) async {
    await _svc.moveAllBatches(itemId, locationId);
    _onDataChanged();
  }

  // ============ 删除（两段式） ============

  Future<void> deleteItems(List<String> itemIds) async {
    await _svc.softDeleteItems(itemIds);
    _ref.invalidate(pendingDeletesProvider);
    // 同一件物品撤销后再删时，旧计时器不能提前结束新的撤销窗口。
    late final Timer timer;
    timer = Timer(UndoWindows.deleteDebounce, () async {
      final expired = itemIds.where((id) => _deleteTimers[id] == timer).toSet();
      if (expired.isEmpty) return;
      for (final id in expired) {
        _deleteTimers.remove(id);
      }
      final images = await _svc.purgePendingDeletes(expired: expired);
      if (images.isNotEmpty) {
        await _sweepOrphanImages();
      }
      _ref.invalidate(pendingDeletesProvider);
      _onDataChanged();
    });
    for (final id in itemIds) {
      _deleteTimers[id] = timer;
    }
  }

  Future<void> undoDeleteItems(List<String> itemIds) async {
    await _svc.undoSoftDelete(itemIds);
    for (final id in itemIds) {
      _deleteTimers.remove(id);
    }
    _ref.invalidate(pendingDeletesProvider);
  }

  /// 清空归档（§4.8）：仅清除归档物品，不动流水历史。
  Future<void> clearArchive() async {
    final items = _ref.read(itemsProvider).value ?? const <Item>[];
    final ids = items.where((i) => i.isArchived).map((i) => i.id).toList();
    if (ids.isEmpty) return;
    await _ref.read(inventoryRepositoryProvider).deleteItemsKeepLogs(ids);
    _onDataChanged();
  }

  // ============ 回购 ============

  Future<void> addToRepurchase(String itemId) async {
    await _svc.addToRepurchase(itemId);
    _onDataChanged();
  }

  Future<void> toggleRepurchase(RepurchaseItem r) async {
    await _svc.toggleRepurchaseStatus(r);
    _onDataChanged();
  }

  Future<void> removeRepurchase(String id) async {
    await _svc.removeRepurchase(id);
    _onDataChanged();
  }

  // ============ 分类 / 位置 / 引导 ============

  Future<void> seedOnboarding({required bool withLocations}) async {
    await _ref
        .read(seedServiceProvider)
        .seed(withPresetLocations: withLocations);
    await _settings.markOnboardingDone();
    _onDataChanged();
  }

  Future<void> saveCategory({
    String? id,
    required String name,
    required String icon,
    required String colorKey,
    String? description,
    required int sortOrder,
    required bool isPreset,
  }) async {
    final repo = _ref.read(inventoryRepositoryProvider);
    if (id == null) {
      await repo.insertCategory(CategoriesCompanion.insert(
        id: newId(),
        name: name,
        description: Value(description),
        icon: Value(icon),
        colorKey: Value(colorKey),
        sortOrder: Value(sortOrder),
        isPreset: Value(isPreset),
      ));
    } else {
      await repo.updateCategory(CategoriesCompanion(
        id: Value(id),
        name: Value(name),
        description: Value(description),
        icon: Value(icon),
        colorKey: Value(colorKey),
        sortOrder: Value(sortOrder),
        isPreset: Value(isPreset),
      ));
    }
    _onDataChanged();
  }

  /// 拖拽排序持久化（§5.7）。
  Future<void> saveCategoryOrder(List<Category> list) async {
    await _ref.read(inventoryRepositoryProvider).reorderCategories(
      [
        for (var i = 0; i < list.length; i++) (id: list[i].id, sortOrder: i + 1)
      ],
    );
    _onDataChanged();
  }

  Future<Result<void>> deleteCategory(String id) async {
    final repo = _ref.read(inventoryRepositoryProvider);
    final count = await repo.countItemsOfCategory(id);
    if (count > 0) {
      return Failure('该分类下还有 $count 件在库物品，不能删除');
    }
    await repo.deleteCategory(id);
    return const Success(null);
  }

  Future<void> saveLocation({
    String? id,
    required String name,
    required String region,
    required String icon,
    required int? capacity,
    required int sortOrder,
    required bool isActive,
  }) async {
    final repo = _ref.read(inventoryRepositoryProvider);
    if (id == null) {
      await repo.insertLocation(StorageLocationsCompanion.insert(
        id: newId(),
        name: name,
        region: Value(region),
        icon: Value(icon),
        capacity: Value(capacity),
        sortOrder: Value(sortOrder),
        isActive: const Value(true),
      ));
    } else {
      await repo.updateLocation(StorageLocationsCompanion(
        id: Value(id),
        name: Value(name),
        region: Value(region),
        icon: Value(icon),
        capacity: Value(capacity),
        sortOrder: Value(sortOrder),
        isActive: Value(isActive),
      ));
    }
    _onDataChanged();
  }

  Future<void> deactivateLocation(String id) async {
    await _ref.read(inventoryRepositoryProvider).deactivateLocation(id);
    _onDataChanged();
  }

  /// 删除位置：在库批次先移入 [moveToLocationId]，其余引用置空。
  Future<Result<void>> deleteLocation({
    required String locationId,
    String? moveToLocationId,
  }) =>
      _afterChange(_svc.deleteLocation(
          locationId: locationId, moveToLocationId: moveToLocationId));

  // ============ 备份 / 恢复 / 存储 ============

  Future<File> exportNow() async {
    final f = await _backup.exportBackup(kind: 'manual');
    await _settings.refreshBackupStatus();
    _ref.invalidate(lastBackupInfoProvider);
    return f;
  }

  Future<void> restore(File zip) async {
    await _backup.restoreFromZip(zip);
    await _refreshAfterRestore();
  }

  Future<List<({File file, DateTime modified, int size})>> listLocalExports() =>
      _backup.listLocalExports();

  Future<void> _refreshAfterRestore() async {
    for (final timer in _deleteTimers.values) {
      timer.cancel();
    }
    _deleteTimers.clear();
    _ref.invalidate(pendingDeletesProvider);
    _ref.invalidate(lastBackupInfoProvider);
    try {
      await _settings.reloadAfterRestore();
      _onDataChanged();
      if (!_ref.read(settingsProvider).dailySummaryEnabled) {
        await rescheduleReminderSummaries();
      }
    } catch (error, stack) {
      // 数据已提交。刷新界面或通知失败时不能误报整次恢复失败。
      developer.log('恢复后刷新失败', error: error, stackTrace: stack);
    }
  }

  Future<bool> runAutoBackupNow() async {
    final ok = await _backup.exportBackupSafely(kind: 'auto');
    await _settings.refreshBackupStatus();
    if (ok) await _sweepOrphanImages();
    _ref.invalidate(lastBackupInfoProvider);
    return ok;
  }

  Future<({int db, int images, int backups, int cache})> storageUsage() =>
      _backup.storageUsage();

  Future<void> clearCache() => _backup.clearCache();

  // ============ 坚果云 WebDAV 同步（§7.2） ============

  /// 读取已保存的坚果云凭据；账号或应用密码未配置时返回 null。
  Future<WebDavCredentials?> _savedCloudCredentials() async {
    final s = _ref.read(settingsProvider);
    if (s.cloudSyncUser.trim().isEmpty) return null;
    final token = await _ref
        .read(inventoryRepositoryProvider)
        .getSetting(SettingKeys.cloudSyncToken);
    if (token == null || token.isEmpty) return null;
    return WebDavCredentials(
        url: s.cloudSyncUrl, user: s.cloudSyncUser, token: token);
  }

  Future<void> saveCloudSyncConfig({
    required String url,
    required String user,
    String? token,
  }) async {
    await _settings.setCloudSyncConfig(url: url, user: user, token: token);
  }

  Future<void> setCloudSyncOptions({int? keepCount, bool? autoPush}) async {
    await _settings.setCloudSyncOptions(
        keepCount: keepCount, autoPush: autoPush);
  }

  Future<({bool ok, String message})> testCloudSync() async {
    final c = await _savedCloudCredentials();
    if (c == null) {
      return (ok: false, message: '请先保存账号与应用密码');
    }
    final r = await _cloudSync.testConnection(c);
    return (ok: r.ok, message: r.message);
  }

  /// 立即推送备份到坚果云（导出 → 上传 → 按保留数清理），并记录推送状态。
  Future<({bool ok, String message})> pushCloudBackup() async {
    final c = await _savedCloudCredentials();
    if (c == null) {
      return (ok: false, message: '请先保存账号与应用密码');
    }
    final s = _ref.read(settingsProvider);
    try {
      final entry =
          await _cloudSync.uploadBackup(c, keepCount: s.cloudSyncKeepCount);
      await _recordCloudSync(ok: true, error: '');
      return (ok: true, message: '已推送 ${entry.name}');
    } on SyncException catch (e) {
      await _recordCloudSync(ok: false, error: e.message);
      return (ok: false, message: e.message);
    } catch (e) {
      await _recordCloudSync(ok: false, error: '$e');
      return (ok: false, message: '推送失败：$e');
    }
  }

  Future<void> _recordCloudSync(
      {required bool ok, required String error}) async {
    await _ref.read(inventoryRepositoryProvider).setSettings({
      SettingKeys.cloudSyncLastAt: DateTime.now().toIso8601String(),
      SettingKeys.cloudSyncLastOk: ok ? '1' : '0',
      SettingKeys.cloudSyncLastError: error,
    });
    await _settings.refreshCloudSyncStatus();
  }

  Future<List<CloudBackupEntry>> loadCloudBackups() async {
    final c = await _savedCloudCredentials();
    if (c == null) throw const SyncException('请先保存账号与应用密码');
    return _cloudSync.listBackups(c);
  }

  /// 从云端备份恢复：下载 → 全量覆盖导入（内含后悔药预导出）。
  Future<void> restoreCloudBackup(String name) async {
    final c = await _savedCloudCredentials();
    if (c == null) throw const SyncException('请先保存账号与应用密码');
    await _cloudSync.restoreBackup(c, name);
    await _refreshAfterRestore();
  }

  Future<void> deleteCloudBackup(String name) async {
    final c = await _savedCloudCredentials();
    if (c == null) throw const SyncException('请先保存账号与应用密码');
    await _cloudSync.deleteBackup(c, name);
  }

  /// 铃铛点击：申请通知权限（拒绝则降级站内红点，不反复弹）→ 置当日已读。
  Future<void> onBellTapped() async {
    final s = _ref.read(settingsProvider);
    if (s.dailySummaryEnabled) {
      await _ref.read(notificationServiceProvider).requestPermission();
    }
    await _settings.markBellRead();
  }
}

/// 最近一次备份信息（状态行展示）。
final lastBackupInfoProvider =
    FutureProvider<({DateTime? at, int? size, bool ok, String error})>(
        (ref) async {
  final s = ref.watch(settingsProvider);
  return (
    at: s.lastBackupAt,
    size: s.lastBackupSize,
    ok: s.lastBackupOk,
    error: s.lastBackupError
  );
});

final inventoryActionsProvider = Provider<InventoryActions>((ref) {
  return InventoryActions(ref);
});
