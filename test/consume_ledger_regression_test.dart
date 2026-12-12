import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmpantry/core/constants/app_constants.dart';
import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/data/services/backup_service.dart';
import 'package:warmpantry/data/services/image_service.dart';
import 'package:warmpantry/data/services/inventory_service.dart';
import 'package:warmpantry/data/services/seed_service.dart';

void main() {
  late AppDatabase db;
  late DriftInventoryRepository repo;
  late InventoryService service;
  final day = DateTime(2026, 12, 1);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = DriftInventoryRepository(db);
    service = InventoryService(repo);
    await repo.insertItem(ItemsCompanion.insert(
      id: 'milk',
      name: '牛奶',
      categoryId: 'food',
      createdAt: day,
      updatedAt: day,
    ));
  });
  tearDown(() => db.close());

  Future<void> batch(String id, double amount,
          {String unit = '瓶', int days = 0, String? locationId}) =>
      repo.insertBatch(BatchesCompanion.insert(
        id: id,
        itemId: 'milk',
        initialQuantity: Value(amount),
        remainingQuantity: Value(amount),
        unit: Value(unit),
        locationId: Value(locationId),
        expiryDate: Value(day.add(Duration(days: days))),
        createdAt: day,
        batchLabel: id,
      ));
  Future<double> remaining(String id) async =>
      (await repo.getBatch(id))!.remainingQuantity;
  Future<Result<({String logId, List<BatchDeduction> deductions})>> consume(
          double amount) =>
      service.consumeFifo(
          itemId: 'milk', quantity: amount, source: LogSources.quickConsume);

  test('耐用品拒绝快捷扣减、批次用完和整件用完', () async {
    await batch('A', 1);
    await repo.updateItem(
        const ItemsCompanion(id: Value('milk'), isConsumable: Value(false)));
    expect((await consume(1)).isFailure, isTrue);
    expect((await service.finishBatch(batchId: 'A')).isFailure, isTrue);
    expect((await service.finishAndArchive(itemId: 'milk')).isFailure, isTrue);
    expect(await remaining('A'), 1);
    expect(await repo.getLogs(), isEmpty);
  });

  test('校正保留精度，清零再恢复同步归档，重复确认不产生流水', () async {
    await batch('A', 2.345);
    Future<Result<void>> adjust(double value) =>
        service.adjustRemaining(batchId: 'A', newValue: value);
    await adjust(2.345);
    expect(await repo.getLogs(), isEmpty);
    await adjust(0);
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
    await adjust(2.345);
    final item = (await repo.getItem('milk'))!;
    expect(item.isArchived, isFalse);
    expect(item.archivedAt, isNull);
    expect(await remaining('A'), 2.345);
    expect(
        (await repo.getLogs())
            .where((l) => l.type == LogTypes.adjust)
            .every((l) => l.note!.contains('2.345')),
        isTrue);
    expect((await adjust(double.infinity)).isFailure, isTrue);
  });

  test('启动修正旧版正余量归档，正常耗尽归档保留', () async {
    await batch('A', 2);
    await service.adjustRemaining(batchId: 'A', newValue: 1);
    await repo.markArchived('milk', true);
    await db.restoreCorrectedItems();
    expect((await repo.getItem('milk'))!.isArchived, isFalse);
    await consume(1);
    await db.restoreCorrectedItems();
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
  });

  test('编辑旧批次只改对应效期，保留另一批和共享主档', () async {
    await batch('A', 2);
    await batch('B', 3, days: 1);
    final newDate = day.add(const Duration(days: 14));
    final result = await service.saveEdits(
      itemId: 'milk',
      batchId: 'A',
      batchOnly: true,
      name: '旧名称',
      categoryId: 'food',
      isConsumable: false,
      reminderEnabled: false,
      expiryDate: newDate,
    );
    expect(result.isFailure, isFalse);
    expect((await repo.getBatch('A'))!.expiryDate, newDate);
    expect((await repo.getBatch('B'))!.expiryDate,
        day.add(const Duration(days: 1)));
    expect((await repo.getItem('milk'))!.name, '牛奶');
    expect(await remaining('A'), 2);
  });

  test('校正写流水失败时回滚余量', () async {
    await batch('A', 2);
    await db.customStatement(
        'CREATE TRIGGER interrupt_adjust BEFORE INSERT ON inventory_logs '
        "BEGIN SELECT RAISE(ABORT, '模拟流水写入失败'); END");
    expect((await service.adjustRemaining(batchId: 'A', newValue: 0)).isFailure,
        isTrue);
    expect(await remaining('A'), 2);
    expect(await repo.getLogs(), isEmpty);
  });

  test('FIFO 跨批次消耗只记一笔，按流水号撤销还原各批，重复撤销不再入账', () async {
    await batch('A', 1);
    await batch('B', 4, days: 1);
    final result = (await consume(3)).dataOrNull!;
    expect([await remaining('A'), await remaining('B')], [0, 2]);
    expect((await repo.getLogs()).single.quantity, 3);

    final undo = await service.undoConsume(result.logId);
    expect(undo.isFailure, isFalse);
    expect([await remaining('A'), await remaining('B')], [1, 4]);
    expect(await repo.getLogs(), isEmpty);
    expect((await service.undoConsume(result.logId)).isFailure, isTrue);
    expect([await remaining('A'), await remaining('B')], [1, 4]);
  });

  test('并发扣减按事务内余量封顶，流水和库存一致', () async {
    await batch('A', 3);
    await Future.wait([consume(2), consume(2)]);
    final logs = await repo.getLogs();
    expect(await remaining('A'), 0);
    expect(logs.where((l) => l.type == LogTypes.consume).map((l) => l.quantity),
        unorderedEquals([2, 1]));
    expect(logs.where((l) => l.type == LogTypes.archive), hasLength(1));
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
  });

  for (final finish in [false, true]) {
    test('归档写入失败回滚${finish ? '批次用完' : '快捷消耗'}的扣减和流水，重试只记一次', () async {
      await batch('A', 1);
      await db.customStatement(
          'CREATE TRIGGER interrupt_archive BEFORE UPDATE OF is_archived ON items '
          "BEGIN SELECT RAISE(ABORT, '模拟归档写入失败'); END");
      Future<bool> attempt() async => finish
          ? (await service.finishBatch(batchId: 'A')).isFailure
          : (await consume(1)).isFailure;
      expect(await attempt(), isTrue);
      expect(await remaining('A'), 1);
      expect(await repo.getLogs(), isEmpty);
      expect((await repo.getItem('milk'))!.isArchived, isFalse);
      await db.customStatement('DROP TRIGGER interrupt_archive');
      expect(await attempt(), isFalse);
      expect(await remaining('A'), 0);
      expect((await repo.getLogs()).map((l) => l.type),
          unorderedEquals([LogTypes.consume, LogTypes.archive]));
    });
  }

  test('批次已删除时拒绝整笔撤销，并保留其他批次和流水', () async {
    await batch('A', 1);
    await batch('B', 4, days: 1);
    final id = (await consume(3)).dataOrNull!.logId;
    await repo.deleteBatches(['B']);
    expect((await service.undoConsume(id)).isFailure, isTrue);
    expect(await remaining('A'), 0);
    expect((await repo.getLogs()).single.id, id);
  });

  test('整件用完失败保留各批库存，丢弃与用完并发重试只生成一次归档', () async {
    await batch('A', 1);
    await batch('B', 4, days: 1);
    await db.customStatement(
        'CREATE TRIGGER interrupt_item_archive BEFORE UPDATE OF is_archived ON items '
        "BEGIN SELECT RAISE(ABORT, '模拟标记归档失败'); END");
    expect((await service.finishAndArchive(itemId: 'milk')).isFailure, isTrue);
    expect([await remaining('A'), await remaining('B')], [1, 4]);
    expect(await repo.getLogs(), isEmpty);
    expect((await repo.getItem('milk'))!.isArchived, isFalse);
    await db.customStatement('DROP TRIGGER interrupt_item_archive');
    final results = await Future.wait([
      service.discardAndArchive(itemId: 'milk'),
      service.finishAndArchive(itemId: 'milk'),
    ]);
    expect(results.every((r) => !r.isFailure), isTrue);
    expect(results.first.dataOrNull, results.last.dataOrNull);
    expect([await remaining('A'), await remaining('B')], [0, 0]);
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
    expect((await repo.getLogs()).single.type, LogTypes.archive);
  });

  test('消耗流水留存实际扣减位置，按扣减顺序去重，未知位置留空', () async {
    for (final entry in {'cold': '冰箱', 'shelf': '货架', 'other': '储物间'}.entries) {
      await repo.insertLocation(
          StorageLocationsCompanion.insert(id: entry.key, name: entry.value));
    }
    await batch('A', 1, locationId: 'shelf');
    await batch('B', 1, days: 1, locationId: 'cold');
    await batch('C', 1, days: 2, locationId: 'shelf');
    await batch('D', 1, days: 3);
    await batch('E', 1, days: 4, locationId: 'other');
    final id = (await consume(3.5)).dataOrNull!.logId;
    await repo.updateLocation(const StorageLocationsCompanion(
        id: Value('shelf'), name: Value('更名后的位置')));
    expect((await repo.getLog(id))!.locationText, '来自 货架、冰箱');
    final noLocation =
        (await service.finishBatch(batchId: 'D')).dataOrNull!.logId!;
    expect((await repo.getLog(noLocation))!.locationText, isNull);
  });

  test('默认单位按首批确定，超量请求不会跨计量单位', () async {
    await batch('A', 1);
    await batch('B', 500, unit: 'ml', days: 1);
    await consume(3);
    expect([await remaining('A'), await remaining('B')], [0, 500]);
    final log = (await repo.getLogs()).single;
    expect((log.quantity, log.unit), (1, '瓶'));
  });

  test('指定单位按该单位 FIFO，指定批次即使超量也只扣这一批', () async {
    await batch('A', 1);
    await batch('B', 500, unit: 'ml', days: 1);
    await batch('C', 4, days: 2);
    final ml = await service.consumeFifo(
        itemId: 'milk',
        quantity: 50,
        source: LogSources.quickConsume,
        unit: 'ml');
    expect(ml.dataOrNull!.deductions.single.batch.id, 'B');
    final targeted = await service.consumeFifo(
        itemId: 'milk',
        quantity: 6,
        source: LogSources.quickConsume,
        batchId: 'C');
    expect(targeted.dataOrNull!.deductions.single.amount, 4);
    expect([await remaining('A'), await remaining('B'), await remaining('C')],
        [1, 450, 0]);
    final mismatched = await service.consumeFifo(
        itemId: 'milk',
        quantity: 1,
        source: LogSources.quickConsume,
        batchId: 'A',
        unit: 'ml');
    expect(mismatched.isFailure, isTrue);
    expect(await repo.getLogs(), hasLength(2));
  });

  test('按所见小数扣完多批时，浮点舍入不留下在库尾数', () async {
    await batch('A', 0.1);
    await batch('B', 0.2, days: 1);
    final id = (await consume(0.3)).dataOrNull!.logId;
    expect([await remaining('A'), await remaining('B')], [0, 0]);
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
    expect((await service.undoConsume(id)).isFailure, isFalse);
    expect([await remaining('A'), await remaining('B')], [0.1, 0.2]);
  });

  test('撤销流水删除失败整体回滚，重试仍能精确恢复并取消归档', () async {
    await batch('A', 1);
    await batch('B', 4, days: 1);
    final id = (await consume(5)).dataOrNull!.logId;
    await db.customStatement(
        'CREATE TRIGGER interrupt_undo BEFORE DELETE ON inventory_logs '
        "BEGIN SELECT RAISE(ABORT, '模拟撤销失败'); END");
    expect((await service.undoConsume(id)).isFailure, isTrue);
    expect([await remaining('A'), await remaining('B')], [0, 0]);
    expect(await repo.getLogs(), hasLength(2));
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
    await db.customStatement('DROP TRIGGER interrupt_undo');
    final attempts =
        await Future.wait([service.undoConsume(id), service.undoConsume(id)]);
    expect(attempts.where((r) => !r.isFailure), hasLength(1));
    expect([await remaining('A'), await remaining('B')], [1, 4]);
    expect(await repo.getLogs(), isEmpty);
    expect((await repo.getItem('milk'))!.isArchived, isFalse);
  });

  test('SQLite v1 消耗历史原样迁移，没有明细时不会按首批猜测撤销', () async {
    await db.close();
    db = AppDatabase(NativeDatabase.memory(setup: (sqlite) {
      sqlite.execute(
          'CREATE TABLE inventory_logs (id TEXT PRIMARY KEY, item_id TEXT, '
          'batch_id TEXT, type TEXT, quantity REAL, unit TEXT, location_text TEXT, '
          'source TEXT, note TEXT, created_at INTEGER)');
      sqlite.execute('INSERT INTO inventory_logs VALUES '
          "('old','milk','A','consume',3,'瓶',NULL,'测试','原备注',0)");
      sqlite.execute('PRAGMA user_version=1');
    }));
    final legacyRepo = DriftInventoryRepository(db);
    final log = (await legacyRepo.getLogs()).single;
    expect((log.id, log.quantity, log.note, log.deductionsJson),
        ('old', 3, '原备注', null));
    expect((await InventoryService(legacyRepo).undoConsume(log.id)).isFailure,
        isTrue);
    expect(await legacyRepo.getLog(log.id), log);
  });

  test('ZIP v1 可同时恢复新旧流水，恢复后仍按各批扣量撤销', () async {
    final temp = await Directory.systemTemp.createTemp('warmpantry_receipt_');
    addTearDown(() => temp.delete(recursive: true));
    final backup = BackupService(
        repo: repo,
        seed: SeedService(repo),
        images: ImageService(Directory('${temp.path}/images')),
        backupDir: Directory('${temp.path}/backups'),
        exportDir: Directory('${temp.path}/exports'),
        cacheDir: Directory('${temp.path}/cache'),
        dbFile: File('${temp.path}/db'));
    await batch('A', 1);
    await batch('B', 4, days: 1);
    await repo.insertLogs([
      InventoryLogsCompanion.insert(
        id: 'legacy',
        itemId: 'milk',
        batchId: const Value('A'),
        type: LogTypes.consume,
        quantity: 1,
        unit: '瓶',
        source: LogSources.quickConsume,
        createdAt: day,
      )
    ]);
    final id = (await consume(5)).dataOrNull!.logId;
    final zip = await backup.exportBackup(kind: 'manual');
    await repo.deleteItemsAndBatches(['milk']);
    await backup.restoreFromZip(zip);
    expect((await repo.getItem('milk'))!.isArchived, isTrue);
    expect((await service.undoConsume(id)).isFailure, isFalse);
    expect([await remaining('A'), await remaining('B')], [1, 4]);
    expect((await repo.getItem('milk'))!.isArchived, isFalse);
    expect((await repo.getLogs()).single.id, 'legacy');
  });
}
