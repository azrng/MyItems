import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:warmpantry/core/constants/app_constants.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/services/backup_service.dart';
import 'package:warmpantry/data/services/image_service.dart';
import 'package:warmpantry/data/services/inventory_service.dart';
import 'package:warmpantry/data/services/seed_service.dart';
import 'package:warmpantry/data/services/sync_service.dart';
import 'package:warmpantry/data/services/webdav_client.dart';

/// 真实链路 smoke：drift 建库 → 预置种子 → 入库/消耗/归档 → ZIP 备份 →
/// 清库恢复 → 数据一致（backend-AGENTS.md「至少补一项真实链路或等价验证」）。
void main() {
  late Directory tmp;
  late AppDatabase db;
  late DriftInventoryRepository repo;
  late InventoryService svc;
  late BackupService backup;
  late Map<String, String> localSettings;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('warmpantry_test');
    db = AppDatabase(NativeDatabase(File(p.join(tmp.path, 'test.sqlite'))));
    repo = DriftInventoryRepository(db);
    svc = InventoryService(repo);
    final images = ImageService(Directory(p.join(tmp.path, 'images')));
    backup = BackupService(
      repo: repo,
      images: images,
      seed: SeedService(repo),
      backupDir: Directory(p.join(tmp.path, 'backups')),
      exportDir: Directory(p.join(tmp.path, 'exports')),
      cacheDir: Directory(p.join(tmp.path, 'cache')),
      dbFile: File(p.join(tmp.path, 'test.sqlite')),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Map<String, dynamic> manifest() => {
        'format': backupFormatId,
        'schemaVersion': 1,
        'exportedAt': DateTime(2026).toIso8601String(),
        'categories': [
          {'id': 'new-cat', 'name': '导入分类'}
        ],
        'locations': [],
        'items': [
          {'id': 'new-item', 'name': '导入物品', 'categoryId': 'new-cat'}
        ],
        'batches': [
          {'id': 'new-batch', 'itemId': 'new-item', 'imagePath': 'photo.png'}
        ],
        'inventoryLogs': [],
        'repurchases': [],
        'settings': {'nickname': '导入昵称'},
      };

  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4wMDwHwAExAHw6IW2pAAAAABJRU5ErkJggg==');

  Future<File> makeZip(Map<String, dynamic> data,
      {Map<String, List<int>> photos = const {}}) async {
    final archive = Archive()
      ..addFile(ArchiveFile.string('backup.json', jsonEncode(data)));
    for (final entry in photos.entries) {
      archive.addFile(
          ArchiveFile('images/${entry.key}', entry.value.length, entry.value)
            ..compress = false);
    }
    return File(p.join(tmp.path, 'incoming.myitems.zip'))
        .writeAsBytes(ZipEncoder().encode(archive)!);
  }

  Future<void> createLocalData() async {
    await repo
        .insertCategory(CategoriesCompanion.insert(id: 'old-cat', name: '原分类'));
    await repo.insertLocation(
        StorageLocationsCompanion.insert(id: 'old-place', name: '原位置'));
    final intake = await svc.saveIntake(
        name: '原物品',
        categoryId: 'old-cat',
        isConsumable: true,
        reminderEnabled: true,
        locationId: 'old-place',
        quantity: 3,
        unit: '盒',
        imagePath: 'old.png');
    final item = (intake as Success<Item>).data;
    await repo.upsertRepurchase(RepurchaseItemsCompanion.insert(
        id: 'old-cart', itemId: item.id, createdAt: DateTime(2026)));
    await repo.setSetting('local-only', '原设置');
    localSettings = await repo.getAllSettings();
    await backup.images.ensureDir();
    await backup.images.resolve('old.png')!.writeAsBytes(png);
  }

  Future<void> expectLocalData() async {
    expect((await repo.getCategories()).map((c) => c.id), ['old-cat']);
    expect((await repo.getLocations()).single.id, 'old-place');
    expect((await repo.watchItems().first).single.name, '原物品');
    final batch = (await repo.watchBatches().first).single;
    expect(batch.remainingQuantity, 3);
    expect(batch.imagePath, 'old.png');
    expect((await repo.getLogs()).single.batchId, batch.id);
    expect((await repo.watchRepurchases().first).single.id, 'old-cart');
    expect(await repo.getAllSettings(), localSettings);
    expect(await backup.images.resolve('old.png')!.readAsBytes(), png);
    expect(await backup.images.resolve('photo.png')!.exists(), isFalse);
  }

  test('逐个拒绝缺失或错型的数据区段，保留本机内容', () async {
    await createLocalData();
    for (final name in [
      'categories',
      'locations',
      'items',
      'batches',
      'inventoryLogs',
      'repurchases',
      'settings'
    ]) {
      for (final data in [
        manifest()..remove(name),
        manifest()..[name] = true
      ]) {
        final zip = await makeZip(data);
        await expectLater(
            backup.restoreFromZip(zip), throwsA(isA<BackupException>()),
            reason: name);
        await expectLocalData();
      }
    }
    for (final data in [
      manifest()..['schemaVersion'] = 2,
      manifest()..['items'] = [false],
      manifest()..['settings'] = {'bad': []}
    ]) {
      await expectLater(backup.restoreFromZip(await makeZip(data)),
          throwsA(isA<BackupException>()));
      await expectLocalData();
    }
  });

  test('损坏的照片在云端恢复时拒绝覆盖，下载缓存得到清理', () async {
    await createLocalData();
    final zip = await makeZip(manifest(), photos: {'photo.png': png});
    final bytes = await zip.readAsBytes();
    final at = latin1.decode(bytes).indexOf(latin1.decode(png));
    expect(at, greaterThan(0), reason: '仅损坏 ZIP 中实际的图片字节');
    bytes[at + 12] ^= 1;
    final dav = _DownloadDav(bytes);
    addTearDown(dav.close);
    await expectLater(
        CloudSyncService(backup: backup, webdav: dav).restoreBackup(
            const WebDavCredentials(
                url: 'https://local.invalid', user: '', token: ''),
            'backup.zip'),
        throwsA(isA<BackupException>()));
    await expectLocalData();
    expect(await backup.cacheDir.list().isEmpty, isTrue);
  });

  test('CRC 正确但照片内容无法解码时保留本机数据', () async {
    await createLocalData();
    final zip = await makeZip(manifest(), photos: {
      'photo.png': [1, 2, 3]
    });
    await expectLater(
        backup.restoreFromZip(zip), throwsA(isA<BackupException>()));
    await expectLocalData();
    expect(await backup.listLocalExports(), isEmpty);
  });

  test('含损坏照片的导出不会发布为可恢复备份', () async {
    await createLocalData();
    await backup.images.resolve('old.png')!.writeAsBytes([1, 2, 3]);
    await expectLater(
        backup.exportBackup(kind: 'manual'), throwsA(isA<BackupException>()));
    expect(await backup.exportDir.list().isEmpty, isTrue);
    expect(await repo.getAllSettings(), localSettings);
    expect(await backup.autoBackupIfNeeded(), isFalse);
    expect(await repo.getSetting(SettingKeys.lastBackupOk), '0');
  });

  test('第二张照片写入目标被目录占用时，清理已创建照片并保留本机数据', () async {
    await createLocalData();
    await Directory(p.join(backup.images.imagesDir.path, 'blocked.png'))
        .create();
    final zip = await makeZip(manifest(),
        photos: {'photo.png': png, 'blocked.png': png});
    await expectLater(
        backup.restoreFromZip(zip),
        throwsA(isA<BackupException>()
            .having((e) => e.message, '照片文件名', contains('blocked.png'))));
    await expectLocalData();
    expect(
        await Directory(p.join(backup.images.imagesDir.path, 'blocked.png'))
            .exists(),
        isTrue);
  });

  for (final failure in ['设置', '预置']) {
    test('$failure 写入时 SQLite 中断，恢复整个事务并清理导入照片', () async {
      await createLocalData();
      final target = failure == '设置'
          ? "settings_entries WHEN NEW.key = 'nickname'"
          : 'categories WHEN NEW.is_preset = 1';
      await db.customStatement(
          'CREATE TRIGGER fail_restore BEFORE INSERT ON $target '
          "BEGIN SELECT RAISE(ABORT, 'restore interrupted'); END");
      final zip = await makeZip(manifest(), photos: {'photo.png': png});
      await expectLater(
          backup.restoreFromZip(zip),
          throwsA(predicate<Object>(
              (e) => e.toString().contains('restore interrupted'))));
      await expectLocalData();
    });
  }

  test('同名照片按备份内容恢复批次和草稿，缺图批次清除引用', () async {
    await createLocalData();
    final previous = backup.images.resolve('photo.png')!;
    await previous.writeAsBytes([0, 1]);
    final data = manifest();
    (data['batches'] as List)
        .add({'id': 'no-photo', 'itemId': 'new-item', 'imagePath': 'old.png'});
    data['settings'] = {
      SettingKeys.draft: jsonEncode({'imageName': 'photo.png'})
    };
    await backup
        .restoreFromZip(await makeZip(data, photos: {'photo.png': png}));
    final rows = await repo.watchBatches().first;
    final name = rows.singleWhere((b) => b.id == 'new-batch').imagePath;
    expect(name, isNotNull);
    expect(await backup.images.resolve(name)!.readAsBytes(), png);
    expect(await previous.readAsBytes(), [0, 1]);
    expect(jsonDecode((await repo.getSetting(SettingKeys.draft))!)['imageName'],
        name);
    expect(rows.singleWhere((b) => b.id == 'no-photo').imagePath, isNull);
    expect(await repo.getSetting('local-only'), isNull);
  });

  test('显式空表可恢复；同一秒创建的留存点可以独立回读', () async {
    await createLocalData();
    final data = manifest();
    for (final key in ['categories', 'items', 'batches']) {
      data[key] = [];
    }
    data['settings'] = {};
    final incoming = await makeZip(data);
    await backup.restoreFromZip(incoming);
    expect(await repo.watchItems().first, isEmpty);
    expect(await repo.getAllSettings(), isEmpty);
    expect((await repo.getCategories()).length, 8);
    final saved =
        (await backup.exportDir.list().where((e) => e is File).toList()).single
            as File;
    final original = await saved.readAsBytes();
    await backup.restoreFromZip(saved);
    expect(await saved.readAsBytes(), original);
    expect(await repo.getSetting('local-only'), '原设置');
    expect(await backup.exportDir.list().where((e) => e is File).length, 2);
  });

  test('只有自动备份时也能找回并恢复，恢复前留存点与自动备份均可见', () async {
    await createLocalData();
    final zip = await backup.exportBackup(kind: 'auto');
    final snapshot = (await backup.listLocalExports()).single;
    expect(snapshot.file.path, zip.path);
    expect(snapshot.kind, LocalBackupKind.automatic);
    await backup.restoreFromZip(await makeZip(manifest()));
    expect((await repo.watchItems().first).single.name, '导入物品');
    await backup.restoreFromZip(snapshot.file);
    expect((await repo.watchItems().first).single.name, '原物品');
    expect(await backup.listLocalExports(), hasLength(3));
  });

  test('本机导出按时间列出留存点和旧版手动 ZIP，可直接恢复旧版手动文件', () async {
    expect(await backup.listLocalExports(), isEmpty);
    final dir = await backup.exportDir.create();
    final old =
        await File(p.join(dir.path, 'warmpantry_pre_restore_old.myitems.zip'))
            .writeAsBytes([1]);
    await old.setLastModified(DateTime(2020));
    final recent =
        await File(p.join(dir.path, 'warmpantry_pre_restore_new.myitems.zip'))
            .writeAsBytes([2, 3]);
    final manual = await (await makeZip(manifest())).copy(
        p.join(dir.path, 'warmpantry_backup_20260829-060000.myitems.zip'));
    await manual.setLastModified(DateTime(2022));
    await File(p.join(dir.path, 'unrelated.myitems.zip')).create();
    await File(p.join(dir.path, 'warmpantry_pre_restore_partial.part'))
        .create();
    await Directory(
            p.join(dir.path, 'warmpantry_pre_restore_folder.myitems.zip'))
        .create();
    final snapshots = await backup.listLocalExports();
    expect(snapshots.map((s) => s.file.path),
        [recent.path, manual.path, old.path]);
    expect(snapshots.map((s) => s.size), [2, await manual.length(), 1]);
    await backup.restoreFromZip(snapshots[1].file);
    expect((await repo.watchItems().first).single.name, '导入物品');
  });

  test('并发恢复按次序保留各自开始前的数据库快照', () async {
    await createLocalData();
    final first =
        await (await makeZip(manifest())).copy(p.join(tmp.path, 'first.zip'));
    final secondManifest = manifest();
    secondManifest['settings'] = {'nickname': '最后恢复'};
    final second = await makeZip(secondManifest);
    await Future.wait(
        [backup.restoreFromZip(first), backup.restoreFromZip(second)]);
    expect(await repo.getAllSettings(), {'nickname': '最后恢复'});
    final snapshots = await backup.listLocalExports();
    expect(snapshots, hasLength(2));
    final before = <Map<String, dynamic>>[];
    for (final snapshot in snapshots) {
      final entry = ZipDecoder()
          .decodeBytes(await snapshot.file.readAsBytes(), verify: true)
          .findFile('backup.json')!;
      before.add(jsonDecode(utf8.decode(entry.content as List<int>))['settings']
          as Map<String, dynamic>);
    }
    expect(
        before,
        unorderedEquals([
          localSettings,
          {'nickname': '导入昵称'}
        ]));
  });

  test('备份往返：导出→清空→恢复→数据一致', () async {
    // 1. 种子 + 一笔业务数据
    await SeedService(repo).seed(withPresetLocations: true);
    final cats = await repo.getCategories();
    final locs = await repo.getLocations();
    expect(cats.length, 8, reason: '预置 8 分类');
    expect(locs.length, 8, reason: '预置 8 位置');

    final saved = await svc.saveIntake(
      name: '全麦吐司',
      categoryId: cats.first.id,
      isConsumable: true,
      reminderEnabled: true,
      locationId: locs.first.id,
      quantity: 2,
      unit: '袋',
      expiryDate: DateTime(2026, 9, 5),
    );
    expect(saved, isA<Success<Item>>());
    final item = (saved as Success<Item>).data;

    // 2. 消耗 1 → 用完归档
    final consume = await svc.consumeFifo(
        itemId: item.id, quantity: 1, source: LogSources.quickConsume);
    expect(consume,
        isA<Success<({String logId, List<BatchDeduction> deductions})>>());
    final finish = await svc.finishAndArchive(itemId: item.id);
    expect(finish, isA<Success<int>>());

    // 3. 导出 ZIP
    final zip = await backup.exportBackup(kind: 'manual');
    expect(await zip.exists(), isTrue);
    expect(zip.path, endsWith('.myitems.zip'));

    // 4. 清库（模拟新手机）
    await repo.replaceAllData(
      categories: [],
      locations: [],
      items: [],
      batches: [],
      logs: [],
      repurchases: [],
    );
    expect(await repo.getCategories(), isEmpty);

    // 5. 恢复 → 数据一致
    await backup.restoreFromZip(zip);
    final restoredItems = await repo.watchItems().first;
    final restoredLogs = await repo.getLogs();
    expect(restoredItems.length, 1);
    expect(restoredItems.first.name, '全麦吐司');
    expect(restoredItems.first.isArchived, isTrue);
    // intake + consume + archive 三条流水
    expect(restoredLogs.map((l) => l.type).toSet(),
        {LogTypes.intake, LogTypes.consume, LogTypes.archive});
    // 恢复后补齐预置
    expect((await repo.getCategories()).length, 8);
  });

  test('自动备份滚动淘汰：仅保留 N 份', () async {
    for (var i = 0; i < 3; i++) {
      await backup.exportBackup(kind: 'auto');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    await repo.setSetting(SettingKeys.backupKeepCount, '2');
    await backup.exportBackup(kind: 'auto');
    final files = (await backup.backupDir.list().toList())
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith('warmpantry_backup_'))
        .toList();
    expect(files.length, 2, reason: '保留版本数=2');
  });
}

class _DownloadDav extends WebDavClient {
  final List<int> bytes;
  _DownloadDav(this.bytes);

  @override
  Future<List<int>> download(WebDavCredentials c, String name) async => bytes;
}
