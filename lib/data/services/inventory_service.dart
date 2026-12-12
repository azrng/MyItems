import 'dart:convert';
import 'dart:developer' as developer;

import 'package:drift/drift.dart' hide Batch;

import '../../core/constants/app_constants.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/result.dart';
import '../database/app_database.dart';
import '../models/consume_receipt.dart';
import '../repositories/inventory_repository.dart';

/// 库存业务编排（requirement.md §4 业务规则）。
/// 数据变更一律经由本服务，保证流水、余量、归档状态一致。
class InventoryService {
  final InventoryRepository repo;
  InventoryService(this.repo);

  // ================= 录入 / 再入库（§4.6） =================

  /// 同名物品检查：返回同名未归档物品，由界面弹层决定「挂新批次」还是「新物品」。
  Future<List<Item>> findSameName(String name) =>
      repo.findByName(name.trim()).then(
          (list) => list.where((e) => !e.isArchived).toList());

  /// 入库： newItem 为空表示挂到 existingItemId 名下新建批次。
  /// [source] 覆盖 intake 流水来源；挂已有批次默认「快捷再入库」，
  /// 添加页同名挂批次应显式传「手动录入」。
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
    String? imagePath,
    String? source,
  }) async {
    if (name.trim().isEmpty) return const Failure('名称不能为空');
    if (!quantity.isFinite || quantity <= 0) return const Failure('数量需要大于 0');
    if (purchasePrice != null && (!purchasePrice.isFinite || purchasePrice < 0)) {
      return const Failure('请输入有效的非负单价');
    }
    final now = DateTime.now();
    final String itemId;
    if (existingItemId != null) {
      itemId = existingItemId;
      await repo.updateItem(ItemsCompanion(
        id: Value(itemId),
        updatedAt: Value(now),
        lastLocationId: Value(locationId),
        // 挂新批次即回到在库：再次入库会复活已归档物品
        isArchived: const Value(false),
        archivedAt: const Value(null),
      ));
    } else {
      itemId = newId();
      await repo.insertItem(ItemsCompanion.insert(
        id: itemId,
        name: name.trim(),
        categoryId: categoryId,
        spec: Value(spec?.trim()),
        icon: Value(icon),
        isConsumable: Value(isConsumable),
        reminderEnabled: Value(reminderEnabled),
        lastLocationId: Value(locationId),
        createdAt: now,
        updatedAt: now,
      ));
    }

    final batchId = newId();
    final location = await repo.getLocation(locationId);
    await repo.insertBatch(BatchesCompanion.insert(
      id: batchId,
      itemId: itemId,
      initialQuantity: Value(quantity),
      remainingQuantity: Value(quantity),
      unit: Value(unit),
      locationId: Value(locationId),
      expiryDate: Value(expiryDate),
      notes: Value(notes?.trim()),
      purchasePrice: Value(purchasePrice),
      purchaseDate: Value(purchaseDate),
      imagePath: Value(imagePath),
      batchLabel: Fmt.date(now).replaceAll('-', ''),
      createdAt: now,
    ));

    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: newId(),
        itemId: itemId,
        batchId: Value(batchId),
        type: LogTypes.intake,
        quantity: quantity,
        unit: unit,
        locationText: Value(location == null ? null : '来自 ${location.name}'),
        source: source ??
            (existingItemId == null ? LogSources.manual : LogSources.quickIntake),
        note: const Value(null),
        createdAt: now,
      ),
    ]);
    await repo.setSetting(SettingKeys.lastUsedUnit, unit);

    final item = await repo.getItem(itemId);
    return Success(item!);
  }

  // ================= 消耗（§4.3 消耗落点 = FIFO 批次） =================

  /// 物品在库批次按有效到期日升序（FIFO 扣减顺序）。
  Future<List<Batch>> activeBatchesFifo(String itemId, DateTime now) async {
    final batches = await repo.getBatchesOfItems([itemId]);
    return sortFifo(batches, now);
  }

  static List<Batch> sortFifo(List<Batch> batches, DateTime now) {
    double key(Batch b) {
      final e = ExpiryHelper.effectiveExpiry(
          expiryDate: b.expiryDate, openedAt: b.openedAt, openShelfLifeDays: b.openShelfLifeDays);
      return e?.millisecondsSinceEpoch.toDouble() ?? double.maxFinite;
    }

    final list = batches.where((b) => b.remainingQuantity > 0).toList()
      ..sort((a, b) => key(a).compareTo(key(b)));
    return list;
  }

  /// 指定批次只扣该批，否则按有效到期日扣同单位的批次，封顶至可用余量。
  Future<Result<({String logId, List<BatchDeduction> deductions})>> consumeFifo({
    required String itemId,
    required double quantity,
    required String source,
    String? note,
    String? unit,
    String? batchId,
  }) =>
      _consumeTransaction('消耗', () async {
        if (!quantity.isFinite || quantity <= 0) return const Failure('扣减数量必须大于 0');
        final item = await repo.getItem(itemId);
        if (item == null) return const Failure('物品不存在');
        if (!item.isConsumable) return const Failure('耐用品不参与消耗');
        final now = DateTime.now();
        final fifo = await activeBatchesFifo(itemId, now);
        final candidates = fifo.where((b) => batchId == null || b.id == batchId);
        final targetUnit = unit ?? candidates.firstOrNull?.unit;
        var rest = quantity;
        final deductions = <BatchDeduction>[];
        for (final batch in candidates.where((b) => b.unit == targetUnit)) {
          // 十进制数量逐批相减会产生浮点尾数，接近整批时按实际余量扣尽。
          final stock = batch.remainingQuantity;
          final take = stock - rest <= stock * 1e-15 ? stock : rest;
          deductions.add(BatchDeduction(batch, take));
          rest -= take;
          if (rest <= quantity * 1e-15) break;
        }
        if (deductions.isEmpty) return const Failure('没有可消耗的在库余量');
        final logId = await _recordConsumption(deductions, now,
            source: source, note: note ?? _multiBatchNote(deductions, deductions.first.batch.unit));
        return Success((logId: logId, deductions: deductions));
      });

  // 在事务外转换错误，保证流水、余量、自动归档全部回滚后才通知界面。
  Future<Result<T>> _consumeTransaction<T>(
      String action, Future<Result<T>> Function() write) async {
    try {
      return await repo.transaction(write);
    } on Exception catch (error, stack) {
      developer.log('$action失败', name: 'InventoryService', error: error, stackTrace: stack);
      return Failure('$action未能保存，请重试');
    }
  }

  Future<String> _recordConsumption(List<BatchDeduction> deductions, DateTime now,
      {required String source, String? note}) async {
    final first = deductions.first.batch;
    await repo.applyDeductions(deductions);
    final archiveId = await _archiveItemWhenEmptied(first.itemId, now);
    final receipt = ConsumeReceipt({for (final d in deductions) d.batch.id: d.amount}, archiveId);
    final logId = newId();
    final locationText = await _consumptionLocationText(deductions);
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: logId,
        itemId: first.itemId,
        batchId: Value(first.id),
        type: LogTypes.consume,
        quantity: deductions.fold<double>(0, (s, d) => s + d.amount),
        unit: first.unit,
        locationText: Value(locationText),
        source: source,
        note: Value(note),
        deductionsJson: Value(jsonEncode(receipt.toJson())),
        createdAt: now,
      ),
    ]);
    return logId;
  }

  Future<String?> _consumptionLocationText(List<BatchDeduction> deductions) async {
    final ids = deductions.map((d) => d.batch.locationId).whereType<String>().toSet();
    if (ids.isEmpty) return null;
    final locations = {for (final loc in await repo.getLocations()) loc.id: loc.name};
    final names = ids.map((id) => locations[id]).whereType<String>().toSet();
    return names.isEmpty ? null : '来自 ${names.join('、')}';
  }

  static const _autoArchiveNote = '最后一批耗尽，自动并入归档';

  /// 耗尽时归档并返回归档流水号，使撤销仅删除这次产生的记录。
  Future<String?> _archiveItemWhenEmptied(String itemId, DateTime now) async {
    final item = await repo.getItem(itemId);
    if (item == null || item.isArchived) return null;
    final batches = await repo.getBatchesOfItems([itemId]);
    if (batches.any((b) => b.remainingQuantity > 0)) return null;
    final archiveId = newId();
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: archiveId,
        itemId: itemId,
        type: LogTypes.archive,
        quantity: 0,
        unit: batches.firstOrNull?.unit ?? '件',
        source: LogSources.quickConsume,
        note: const Value(_autoArchiveNote),
        createdAt: now,
      ),
    ]);
    await repo.markArchived(itemId, true, at: now);
    return archiveId;
  }

  static String? _multiBatchNote(List<BatchDeduction> ds, String unit) {
    if (ds.length <= 1) return null;
    return '跨 ${ds.length} 个批次扣减（FIFO），共 ${Fmt.quantity(ds.fold<double>(0, (s, d) => s + d.amount))} $unit';
  }

  /// 撤销条按流水号恢复逐批扣量。该消耗触发的归档流水随之移除。
  Future<Result<void>> undoConsume(String logId) => _consumeTransaction('撤销', () async {
        final log = await repo.getLog(logId);
        if (log == null || log.type != LogTypes.consume) return const Failure('该流水不可撤销');
        // 升级前的流水只保留首批 ID，无法从总量反推出原始分配。
        final raw = log.deductionsJson;
        if (raw == null) return const Failure('该流水缺少扣减明细，请使用余量校正');
        final receipt = ConsumeReceipt.fromJson(jsonDecode(raw), quantity: log.quantity);
        final item = await repo.getItem(log.itemId);
        if (item == null) return const Failure('物品已删除，无法撤销');
        final archiveId = receipt.archiveLogId;
        if (archiveId != null) {
          final archive = await repo.getLog(archiveId);
          if (archive == null ||
              archive.itemId != item.id ||
              archive.type != LogTypes.archive ||
              archive.note != _autoArchiveNote) {
            return const Failure('归档记录已变化，无法撤销');
          }
        }
        if (item.isArchived) {
          final latest = await repo.getLatestLogOfType(item.id, LogTypes.archive);
          if (archiveId == null || latest?.id != archiveId) {
            return const Failure('物品已另行归档，无法撤销该笔消耗');
          }
        }

        final batches = {
          for (final b in await repo.getBatchesOfItems([item.id])) b.id: b
        };
        final updates = <BatchesCompanion>[];
        for (final entry in receipt.amounts.entries) {
          final batch = batches[entry.key];
          if (batch == null || batch.unit != log.unit) return const Failure('原批次已变化，无法撤销');
          updates.add(BatchesCompanion(
            id: Value(batch.id),
            remainingQuantity: Value(batch.remainingQuantity + entry.value),
          ));
        }
        for (final update in updates) {
          await repo.updateBatch(update);
        }
        await repo.deleteLog(logId);
        if (archiveId != null) await repo.deleteLog(archiveId);
        if (item.isArchived) await repo.markArchived(item.id, false);
        return const Success(null);
      });

  // ================= 用完归档（§4.3 / §4.4） =================

  /// 「✓ 用完」确认后：余量清零 + archive 流水 + 物品归档。返回告别语陪伴天数。
  Future<Result<int>> finishAndArchive({required String itemId}) =>
      _consumeTransaction('归档', () async {
        final now = DateTime.now();
        final item = await repo.getItem(itemId);
        if (item == null) return const Failure('物品不存在');
        if (!item.isConsumable) return const Failure('耐用品不参与消耗');
        final days = (item.archivedAt ?? now).difference(item.createdAt).inDays;
        final result = Success(days < 0 ? 0 : days);
        if (item.isArchived) return result;
        final batches = await repo.getBatchesOfItems([itemId]);
        final active = batches.where((b) => b.remainingQuantity > 0).toList();
        if (active.isNotEmpty) {
          await repo
              .applyDeductions(active.map((b) => BatchDeduction(b, b.remainingQuantity)).toList());
        }
        final firstUnit = batches.isEmpty ? '件' : batches.first.unit;
        final location =
            item.lastLocationId == null ? null : await repo.getLocation(item.lastLocationId!);
        await repo.insertLogs([
          InventoryLogsCompanion.insert(
            id: newId(),
            itemId: itemId,
            batchId: const Value(null),
            type: LogTypes.archive,
            quantity: 0,
            unit: firstUnit,
            locationText: Value(location == null ? null : '来自 ${location.name}'),
            source: LogSources.manual,
            note: const Value(null),
            createdAt: now,
          ),
        ]);
        await repo.markArchived(itemId, true, at: now);
        return result;
      });

  /// 「不要了，标记用完并入归档」（过期处置引导，§5.13）。
  Future<Result<int>> discardAndArchive({required String itemId}) =>
      finishAndArchive(itemId: itemId);

  /// 批次级「✓完」：仅清零该批次并写消耗流水；
  /// 物品全部批次耗尽时才自动归档（带标记，undoConsume 可回滚）。
  /// 返回 (流水 id, 实际清零量)，供撤销条与 toast 文案。
  Future<Result<({String? logId, double qty})>> finishBatch({
    required String batchId,
  }) =>
      _consumeTransaction('批次用完', () async {
        final batch = await repo.getBatch(batchId);
        if (batch == null) return const Failure('批次不存在');
        final item = await repo.getItem(batch.itemId);
        if (item == null) return const Failure('物品不存在');
        if (!item.isConsumable) return const Failure('耐用品不参与消耗');
        final qty = batch.remainingQuantity;
        final now = DateTime.now();
        if (qty <= 0) {
          await _archiveItemWhenEmptied(batch.itemId, now);
          return const Success((logId: null, qty: 0.0));
        }
        final logId = await _recordConsumption([BatchDeduction(batch, qty)], now,
            source: LogSources.quickConsume, note: '批次 #${batch.batchLabel} 标记用完');
        return Success((logId: logId, qty: qty));
      });

  /// 删除指定批次（§5.13）：物理删除 + 流水留痕；
  /// 物品因此无任何批次时自动归档，避免物品在库/归档两不沾。
  Future<Result<void>> deleteBatch({required String batchId}) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    await repo.deleteBatches([batchId]);
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: newId(),
        itemId: batch.itemId,
        batchId: const Value(null),
        type: LogTypes.adjust,
        quantity: batch.remainingQuantity,
        unit: batch.unit,
        locationText: const Value(null),
        source: LogSources.adjust,
        note: Value('删除批次 #${batch.batchLabel}（余量 ${Fmt.quantity(batch.remainingQuantity)} ${batch.unit}）'),
        createdAt: DateTime.now(),
      ),
    ]);
    await _archiveItemWhenEmptied(batch.itemId, DateTime.now());
    return const Success(null);
  }

  // ================= 开封追踪（§4.2） =================

  Future<Result<void>> openBatch({
    required String batchId,
    required DateTime openedAt,
    required int? shelfLifeDays,
  }) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      openedAt: Value(openedAt),
      openShelfLifeDays: Value(shelfLifeDays),
    ));
    await _writeAdjustLog(batch, '开封', openedAt: openedAt);
    return const Success(null);
  }

  /// 取消开封：清空开封字段并留痕。
  Future<Result<void>> cancelOpen(String batchId) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      openedAt: const Value(null),
      openShelfLifeDays: const Value(null),
    ));
    await _writeAdjustLog(batch, '取消开封');
    return const Success(null);
  }

  /// 修改开封日期 / 限期天数：记录旧值保证可追溯。
  Future<Result<void>> updateOpenInfo({
    required String batchId,
    required DateTime openedAt,
    required int? shelfLifeDays,
  }) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      openedAt: Value(openedAt),
      openShelfLifeDays: Value(shelfLifeDays),
    ));
    await _writeAdjustLog(batch, '调整开封信息（原：${batch.openedAt == null ? '未开封' : Fmt.date(batch.openedAt!)}'
        '${batch.openShelfLifeDays == null ? '' : ' / ${batch.openShelfLifeDays} 天'}）');
    return const Success(null);
  }

  // ================= 余量校正 / 移位（§4.3 / §5.13） =================

  Future<Result<void>> adjustRemaining({
    required String batchId,
    required double newValue,
    String? reason,
  }) =>
      _consumeTransaction('校正', () async {
        final batch = await repo.getBatch(batchId);
        if (batch == null) return const Failure('批次不存在');
        if (!newValue.isFinite || newValue < 0) {
          return const Failure('请输入有效的非负余量');
        }
        final item = await repo.getItem(batch.itemId);
        if (item == null) return const Failure('物品不存在');
        if (newValue > 0 && item.isArchived) {
          await repo.markArchived(item.id, false);
        }
        if (batch.remainingQuantity == newValue) return const Success(null);
        await repo.updateBatch(BatchesCompanion(
          id: Value(batchId),
          remainingQuantity: Value(newValue),
        ));
        await repo.insertLogs([
          InventoryLogsCompanion.insert(
            id: newId(),
            itemId: batch.itemId,
            batchId: Value(batchId),
            type: LogTypes.adjust,
            quantity: newValue,
            unit: batch.unit,
            locationText: const Value(null),
            source: LogSources.adjust,
            note: Value(
                '校正：${Fmt.exactQuantity(batch.remainingQuantity)} → ${Fmt.exactQuantity(newValue)}'
                '${reason == null || reason.isEmpty ? '' : '（$reason）'}'),
            createdAt: DateTime.now(),
          ),
        ]);
        if (newValue == 0) {
          await _archiveItemWhenEmptied(batch.itemId, DateTime.now());
        }
        return const Success(null);
      });

  Future<Result<void>> moveBatch({
    required String batchId,
    required String? locationId,
  }) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    String? locationText;
    if (locationId != null) {
      final loc = await repo.getLocation(locationId);
      locationText = '移位至 ${loc?.name ?? '未知位置'}';
    }
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      locationId: Value(locationId),
    ));
    if (locationId != null) {
      await _writeAdjustLog(batch, locationText!);
    }
    return const Success(null);
  }

  /// 删除位置：在库批次须先移入 [moveToLocationId]（逐批留移位痕），
  /// 其余引用（已耗尽批次 / 物品默认位置）统一置空，最后删除位置行。
  Future<Result<void>> deleteLocation({
    required String locationId,
    String? moveToLocationId,
  }) async {
    final location = await repo.getLocation(locationId);
    if (location == null) return const Failure('位置不存在');
    final all = await repo.getBatchesAtLocation(locationId);
    final occupied =
        all.where((b) => b.remainingQuantity > 0).toList();
    if (occupied.isNotEmpty && moveToLocationId == null) {
      return Failure('该位置还有 ${occupied.length} 个批次存放，请先移动到其他位置');
    }
    if (moveToLocationId != null && occupied.isNotEmpty) {
      final target = await repo.getLocation(moveToLocationId);
      if (target == null) return const Failure('目标位置不存在');
      for (final b in occupied) {
        await moveBatch(batchId: b.id, locationId: moveToLocationId);
      }
    }
    await repo.detachLocation(locationId);
    await repo.deleteLocation(locationId);
    return const Success(null);
  }

  Future<void> _writeAdjustLog(Batch batch, String note, {DateTime? openedAt}) {
    return repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: newId(),
        itemId: batch.itemId,
        batchId: Value(batch.id),
        type: LogTypes.adjust,
        quantity: batch.remainingQuantity,
        unit: batch.unit,
        locationText: const Value(null),
        source: LogSources.adjust,
        note: Value(note),
        createdAt: openedAt ?? DateTime.now(),
      ),
    ]);
  }

  // ================= 删除（§4.8 两段式软删缓冲） =================

  /// 确认删除：先进入待删集合（持久化），界面立即移除；超时/退出后 purge。
  Future<List<String>> softDeleteItems(List<String> itemIds) =>
      repo.transaction(() async {
        final next = {...await repo.pendingDeleteIds(), ...itemIds}.toList();
        await repo.setSetting(SettingKeys.pendingDeletes, next.join(','));
        return next;
      });

  /// 撤销软删。
  Future<void> undoSoftDelete(List<String> itemIds) => repo.transaction(() async {
        final next = (await repo.pendingDeleteIds()).toSet()..removeAll(itemIds);
        await repo.setSetting(SettingKeys.pendingDeletes, next.join(','));
      });

  /// 真正落盘清除（窗口超时 / 离开页面 / 冷启动清扫时调用）。返回被清除物品的图片名。
  Future<List<String>> purgePendingDeletes({Set<String>? expired}) =>
      repo.transaction(() async {
        final pending = (await repo.pendingDeleteIds()).toSet();
        // 冷启动清扫全部残留；运行期间只处理这一轮已到期且仍待删的物品。
        final ids = expired == null
            ? pending.toList()
            : pending.intersection(expired).toList();
        if (ids.isEmpty) return <String>[];
        final batches = await repo.getBatchesOfItems(ids);
        await repo.deleteItemsAndBatches(ids);
        pending.removeAll(ids);
        await repo.setSetting(SettingKeys.pendingDeletes, pending.join(','));
        return batches.map((b) => b.imagePath).whereType<String>().toList();
      });

  // ================= 编辑保存（§4.7） =================

  /// 编辑指定批次时不回写共享主档。余量变化走校正。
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
    String? imagePath,
  }) async {
    final item = await repo.getItem(itemId);
    if (item == null) return const Failure('物品不存在');
    if (!batchOnly) {
      await repo.updateItem(ItemsCompanion(
        id: Value(itemId),
        name: Value(name.trim()),
        spec: Value(spec?.trim()),
        categoryId: Value(categoryId),
        icon: Value(icon),
        isConsumable: Value(isConsumable),
        reminderEnabled: Value(reminderEnabled),
        updatedAt: Value(DateTime.now()),
      ));
    }
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      expiryDate: Value(expiryDate),
      locationId: locationId == null ? const Value(null) : Value(locationId),
      notes: Value(notes?.trim()),
      purchasePrice: Value(purchasePrice),
      purchaseDate: Value(purchaseDate),
      imagePath: imagePath == null ? const Value.absent() : Value(imagePath),
    ));
    return const Success(null);
  }

  // ================= 批量调整（§4.8） =================

  /// 批量改分类（本身可逆，不设撤销）。
  Future<void> changeCategory(String itemId, String categoryId) {
    return repo.updateItem(ItemsCompanion(
      id: Value(itemId),
      categoryId: Value(categoryId),
      updatedAt: Value(DateTime.now()),
    ));
  }

  /// 整物移位：对该物品全部在库批次改位置并留痕。
  Future<void> moveAllBatches(String itemId, String locationId) async {
    final batches = await activeBatchesFifo(itemId, DateTime.now());
    for (final b in batches) {
      await moveBatch(batchId: b.id, locationId: locationId);
    }
    await repo.updateItem(ItemsCompanion(
      id: Value(itemId),
      lastLocationId: Value(locationId),
      updatedAt: Value(DateTime.now()),
    ));
  }

  // ================= 回购（§4.4） =================

  Future<void> addToRepurchase(String itemId) {
    return repo.upsertRepurchase(RepurchaseItemsCompanion.insert(
      id: newId(),
      itemId: itemId,
      status: const Value('待购'),
      createdAt: DateTime.now(),
    ));
  }

  Future<void> toggleRepurchaseStatus(RepurchaseItem r) {
    return repo.upsertRepurchase(RepurchaseItemsCompanion(
      id: Value(r.id),
      itemId: Value(r.itemId),
      status: Value(r.status == '待购' ? '已在购物车' : '待购'),
      createdAt: Value(r.createdAt),
    ));
  }

  Future<void> removeRepurchase(String id) => repo.deleteRepurchase(id);

  // ================= 纯统计（§4.11 口径） =================

  /// 连续记录天数：任意流水即活跃，从最后活跃日回数，中断清零。
  static int streakDays(List<InventoryLog> logs, DateTime now) {
    if (logs.isEmpty) return 0;
    final days = logs
        .map((l) => DateTime(l.createdAt.year, l.createdAt.month, l.createdAt.day))
        .toSet();
    var cursor = DateTime(now.year, now.month, now.day);
    if (!days.contains(cursor)) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!days.contains(cursor)) return 0;
    }
    var streak = 0;
    while (days.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  /// 本周（周一 → 周日）每日消耗件数，与界面固定星期标签对齐；未来日期为 0。
  static List<int> weeklyConsume(List<InventoryLog> logs, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = today.subtract(Duration(days: today.weekday - 1));
    return List.generate(7, (i) {
      final day = weekStart.add(Duration(days: i));
      return logs
          .where((l) =>
              l.type == LogTypes.consume &&
              DateTime(l.createdAt.year, l.createdAt.month, l.createdAt.day) == day)
          .length;
    });
  }

  static int todayConsumeCount(List<InventoryLog> logs, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    return logs
        .where((l) =>
            l.type == LogTypes.consume &&
            DateTime(l.createdAt.year, l.createdAt.month, l.createdAt.day) == today)
        .length;
  }
}
