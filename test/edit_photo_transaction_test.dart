import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:warmpantry/core/constants/app_constants.dart';
import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/core_providers.dart';
import 'package:warmpantry/providers/settings_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late DriftInventoryRepository repo;
  late ProviderContainer container;
  late Directory tmp;
  late Directory images;
  late File before;
  late File picked;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('warmpantry_edit_photo');
    images = await Directory(p.join(tmp.path, 'images')).create();
    before = await File(p.join(images.path, 'old.jpg')).writeAsBytes([1, 2]);
    picked = await File(p.join(tmp.path, 'picked.jpg')).writeAsBytes([3, 4]);
    db = AppDatabase(NativeDatabase.memory());
    repo = DriftInventoryRepository(db);
    final now = DateTime.now();
    await repo.insertItem(ItemsCompanion.insert(
        id: 'item',
        name: '旧名称',
        categoryId: 'food',
        createdAt: now,
        updatedAt: now));
    await repo.insertBatch(BatchesCompanion.insert(
        id: 'batch',
        itemId: 'item',
        imagePath: const Value('old.jpg'),
        batchLabel: '第一批',
        createdAt: now));
    container = ProviderContainer(overrides: [
      inventoryRepositoryProvider.overrideWithValue(repo),
      imageDirProvider.overrideWithValue(images),
      settingsSeedProvider.overrideWithValue(const SettingsState(
          autoBackupEnabled: false, dailySummaryEnabled: false)),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<Result<void>> save({String batchId = 'batch'}) =>
      container.read(inventoryActionsProvider).saveEdits(
            itemId: 'item',
            batchId: batchId,
            name: '新名称',
            categoryId: 'food',
            isConsumable: true,
            reminderEnabled: false,
            pickedImagePath: picked.path,
          );

  test('编辑换图失败时原物品和照片保持一致，重试只保留新图', () async {
    await db.customStatement(
        "CREATE TRIGGER interrupt_edit BEFORE UPDATE ON batches BEGIN SELECT RAISE(ABORT, '模拟写入中断'); END");
    expect((await save()).isFailure, isTrue);
    expect((await repo.getItem('item'))!.name, '旧名称');
    expect((await repo.getBatch('batch'))!.imagePath, 'old.jpg');
    expect(await before.readAsBytes(), [1, 2]);
    expect(await images.list().length, 1);
    await db.customStatement('DROP TRIGGER interrupt_edit');
    expect((await save()).isFailure, isFalse);
    final name = (await repo.getBatch('batch'))!.imagePath!;
    expect((await repo.getItem('item'))!.name, '新名称');
    expect(await File(p.join(images.path, name)).readAsBytes(), [3, 4]);
    expect(await before.exists(), isFalse);
    expect(await images.list().length, 1);
  });

  test('其他批次或草稿共用的旧照片换图后仍可读', () async {
    await repo.insertBatch(BatchesCompanion.insert(
        id: 'second',
        itemId: 'item',
        imagePath: const Value('old.jpg'),
        batchLabel: '第二批',
        createdAt: DateTime.now()));
    expect((await save()).isFailure, isFalse);
    expect((await repo.getBatch('second'))!.imagePath, 'old.jpg');
    expect(await before.readAsBytes(), [1, 2]);
    await repo.setSetting(SettingKeys.draft, '{"imageName":"old.jpg"}');
    expect((await save(batchId: 'second')).isFailure, isFalse);
    expect(await before.readAsBytes(), [1, 2]);
  });

  test('编辑期间目标批次被删除时保留物品和旧图', () async {
    await repo.deleteBatches(['batch']);
    expect((await save()).isFailure, isTrue);
    expect((await repo.getItem('item'))!.name, '旧名称');
    expect(await before.readAsBytes(), [1, 2]);
    expect(await images.list().length, 1);
  });
}
