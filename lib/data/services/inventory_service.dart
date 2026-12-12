import 'package:drift/drift.dart' hide Batch;

import '../../core/constants/app_constants.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/result.dart';
import '../database/app_database.dart';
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

  /// 对物品 FIFO 扣减 qty（跨批次），写入 consume 流水，返回本次扣减明细与流水 id。
  Future<Result<({String logId, List<BatchDeduction> deductions})>> consumeFifo({
    required String itemId,
    required double quantity,
    required String source,
    String? note,
  }) async {
    if (quantity <= 0) return const Failure('扣减数量必须大于 0');
    final now = DateTime.now();
    final fifo = await activeBatchesFifo(itemId, now);
    final inStock = fifo.fold<double>(0, (s, b) => s + b.remainingQuantity);
    final capped = quantity > inStock ? inStock : quantity;
    if (capped <= 0) return const Failure('没有可消耗的在库余量');

    // FIFO 分配
    var rest = capped;
    final deductions = <BatchDeduction>[];
    for (final b in fifo) {
      if (rest <= 0) break;
      final take = rest >= b.remainingQuantity ? b.remainingQuantity : rest;
      deductions.add(BatchDeduction(b, take));
      rest -= take;
    }
    await repo.applyDeductions(deductions);
    final first = fifo.first;
    final logId = newId();
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: logId,
        itemId: itemId,
        batchId: Value(deductions.first.batch.id),
        type: LogTypes.consume,
        quantity: capped,
        unit: first.unit,
        locationText: const Value(null),
        source: source,
        note: Value(note ?? _multiBatchNote(deductions, first.unit)),
        createdAt: now,
      ),
    ]);
    await _archiveItemWhenEmptied(itemId, now, consumeAt: now);
    return Success((logId: logId, deductions: deductions));
  }

  /// 自动归档流水的留痕标记：undoConsume 只回滚带此标记的归档。
  static const _autoArchiveNote = '最后一批耗尽，自动并入归档';

  /// 快捷消耗/校正把最后在库余量清零时，自动并入耗尽归档，
  /// 避免物品既不在物品库也不在归档页（用户视角数据消失）。
  /// 返回 true 表示本次触发了归档；undoConsume 依据此留痕回滚。
  Future<bool> _archiveItemWhenEmptied(String itemId, DateTime now,
      {required DateTime consumeAt}) async {
    final item = await repo.getItem(itemId);
    if (item == null || item.isArchived) return false;
    final batches = await repo.getBatchesOfItems([itemId]);
    if (batches.any((b) => b.remainingQuantity > 0)) return false;
    final firstUnit = batches.isEmpty ? '件' : batches.first.unit;
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: newId(),
        itemId: itemId,
        batchId: const Value(null),
        type: LogTypes.archive,
        quantity: 0,
        unit: firstUnit,
        locationText: const Value(null),
        source: LogSources.quickConsume,
        note: const Value(_autoArchiveNote),
        createdAt: consumeAt,
      ),
    ]);
    await repo.markArchived(itemId, true, at: now);
    return true;
  }

  static String? _multiBatchNote(List<BatchDeduction> ds, String unit) {
    if (ds.length <= 1) return null;
    return '跨 ${ds.length} 个批次扣减（FIFO），共 ${Fmt.quantity(ds.fold<double>(0, (s, d) => s + d.amount))} $unit';
  }

  /// 撤销最近一笔消耗（§3.5：物理删除流水并还原批次余量，仅 5 秒窗口内可用）。
  /// 若该笔消耗把最后余量扣尽并触发了自动归档，一并回滚归档状态。
  Future<Result<void>> undoConsume(String logId) async {
    final logs = await repo.getLogs(limit: 500);
    final log = logs.where((l) => l.id == logId).firstOrNull;
    if (log == null || log.type != LogTypes.consume) return const Failure('该流水不可撤销');
    if (log.batchId != null) {
      final batch = await repo.getBatch(log.batchId!);
      if (batch != null) {
        await repo.updateBatch(BatchesCompanion(
          id: Value(batch.id),
          remainingQuantity: Value(batch.remainingQuantity + log.quantity),
        ));
      }
    }
    await repo.deleteLog(logId);
    await _undoAutoArchiveIfMine(log.itemId, log.createdAt);
    return const Success(null);
  }

  /// 自动归档回滚：物品已归档、归档流水带自动标记且晚于被撤销的消耗时，
  /// 删除该归档流水并恢复在库状态。
  Future<void> _undoAutoArchiveIfMine(String itemId, DateTime consumeAt) async {
    final item = await repo.getItem(itemId);
    if (item == null || !item.isArchived) return;
    final logs = await repo.getLogs(limit: 500);
    final autoArchive = logs
        .where((l) =>
            l.itemId == itemId &&
            l.type == LogTypes.archive &&
            l.note == _autoArchiveNote &&
            !l.createdAt.isBefore(consumeAt))
        .firstOrNull;
    if (autoArchive == null) return;
    await repo.deleteLog(autoArchive.id);
    await repo.markArchived(itemId, false);
  }

  // ================= 用完归档（§4.3 / §4.4） =================

  /// 「✓ 用完」确认后：余量清零 + archive 流水 + 物品归档。返回告别语陪伴天数。
  Future<Result<int>> finishAndArchive({required String itemId}) async {
    final now = DateTime.now();
    final item = await repo.getItem(itemId);
    if (item == null) return const Failure('物品不存在');
    final batches = await repo.getBatchesOfItems([itemId]);
    final active = batches.where((b) => b.remainingQuantity > 0).toList();
    if (active.isNotEmpty) {
      await repo.applyDeductions(
          active.map((b) => BatchDeduction(b, b.remainingQuantity)).toList());
    }
    final firstUnit = batches.isEmpty ? '件' : batches.first.unit;
    final location = item.lastLocationId == null
        ? null
        : await repo.getLocation(item.lastLocationId!);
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
    final days = now.difference(item.createdAt).inDays;
    return Success(days < 0 ? 0 : days);
  }

  /// 「不要了，标记用完并入归档」（过期处置引导，§5.13）。
  Future<Result<int>> discardAndArchive({required String itemId}) =>
      finishAndArchive(itemId: itemId);

  /// 批次级「✓完」：仅清零该批次并写消耗流水；
  /// 物品全部批次耗尽时才自动归档（带标记，undoConsume 可回滚）。
  /// 返回 (流水 id, 实际清零量)，供撤销条与 toast 文案。
  Future<Result<({String? logId, double qty})>> finishBatch({
    required String batchId,
  }) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    final qty = batch.remainingQuantity;
    String? logId;
    if (qty > 0) {
      logId = newId();
      await repo.applyDeductions([BatchDeduction(batch, qty)]);
      await repo.insertLogs([
        InventoryLogsCompanion.insert(
          id: logId,
          itemId: batch.itemId,
          batchId: Value(batchId),
          type: LogTypes.consume,
          quantity: qty,
          unit: batch.unit,
          locationText: const Value(null),
          source: LogSources.quickConsume,
          note: Value('批次 #${batch.batchLabel} 标记用完'),
          createdAt: DateTime.now(),
        ),
      ]);
    }
    await _archiveItemWhenEmptied(batch.itemId, DateTime.now(),
        consumeAt: DateTime.now());
    return Success((logId: logId, qty: qty));
  }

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
    await _archiveItemWhenEmptied(batch.itemId, DateTime.now(),
        consumeAt: DateTime.now());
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
  }) async {
    final batch = await repo.getBatch(batchId);
    if (batch == null) return const Failure('批次不存在');
    if (newValue < 0) return const Failure('余量不能为负');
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
        note: Value('校正：${Fmt.quantity(batch.remainingQuantity)} → ${Fmt.quantity(newValue)}'
            '${reason == null || reason.isEmpty ? '' : '（$reason）'}'),
        createdAt: DateTime.now(),
      ),
    ]);
    if (newValue == 0) {
      await _archiveItemWhenEmptied(batch.itemId, DateTime.now(),
          consumeAt: DateTime.now());
    }
    return const Success(null);
  }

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

  /// 编辑物品：更新主档字段与主批次描述字段；余量变化请走校正（避免账实不符）。
  Future<Result<void>> saveEdits({
    required String itemId,
    required String batchId,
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
    await repo.updateBatch(BatchesCompanion(
      id: Value(batchId),
      expiryDate: Value(expiryDate),
      locationId: locationId == null ? const Value(null) : Value(locationId),
      notes: Value(notes?.trim()),
      purchasePrice: Value(purchasePrice),
      purchaseDate: Value(purchaseDate),
    ));
    if (imagePath != null) {
      await repo.setImagePath(batchId, imagePath);
    }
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
