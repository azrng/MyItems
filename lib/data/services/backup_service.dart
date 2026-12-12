import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart' hide Batch;
import 'package:flutter/foundation.dart' show Uint8List, listEquals;
import 'package:path/path.dart' as p;

import '../../core/constants/app_constants.dart';
import '../../core/utils/formatters.dart';
import '../database/app_database.dart';
import '../models/consume_receipt.dart';
import '../repositories/inventory_repository.dart';
import 'image_service.dart';
import 'seed_service.dart';

/// 备份格式常量（requirement.md §7.1，schema v1 全新基线）。
const backupFormatId = 'azrng.warm_pantry.backup';
const backupSchemaVersion = 1;

enum LocalBackupKind { automatic, manual, preRestore }

typedef LocalBackup = ({
  File file,
  DateTime modified,
  int size,
  LocalBackupKind kind,
});

typedef _BackupData = ({
  List<CategoriesCompanion> categories,
  List<StorageLocationsCompanion> locations,
  List<ItemsCompanion> items,
  List<BatchesCompanion> batches,
  List<InventoryLogsCompanion> logs,
  List<RepurchaseItemsCompanion> repurchases,
  Map<String, String> settings,
  Map<String, dynamic>? draft,
  Map<String, ArchiveFile> photos,
});

/// 完整备份 / 恢复（ZIP = backup.json + images/）。
/// 手动备份和恢复前备份可从应用内另存或恢复，自动备份单独滚动保留。
class BackupService {
  final InventoryRepository repo;
  final ImageService images;
  final SeedService seed;
  final Directory backupDir;
  final Directory exportDir;
  final Directory cacheDir;
  final File dbFile;

  BackupService({
    required this.repo,
    required this.images,
    required this.seed,
    required this.backupDir,
    required this.exportDir,
    required this.cacheDir,
    required this.dbFile,
  });

  // ============ 导出 ============

  /// 执行完整备份并校验。[kind] = auto | manual | sync | pre_restore。
  /// sync 供坚果云推送复用：写缓存目录、不记本地备份状态（云端另有状态键）。
  Future<File> exportBackup({required String kind, bool record = true}) async {
    final dir = switch (kind) {
      'auto' => backupDir,
      'sync' => cacheDir,
      _ => exportDir,
    };
    if (!await dir.exists()) await dir.create(recursive: true);
    final stamp = DateTime.now();
    final prefix = switch (kind) {
      'pre_restore' => 'warmpantry_pre_restore',
      'sync' => 'warmpantry_sync',
      _ => 'warmpantry_backup',
    };
    final id = newId();
    final file = File(p.join(
        dir.path, '${prefix}_${_stamp(stamp)}_$id.myitems.zip'));
    final partial = File(p.join(dir.path, '.$id.part'));
    try {
      await repo.transaction(() => _writeZip(partial));
      if (!await _verifyZip(partial)) {
        throw const BackupException('校验未通过，请重新导出');
      }
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
    if (record) await _recordSuccess(file);
    if (kind == 'auto') await _rollOldBackups();
    return file;
  }

  String _stamp(DateTime t) =>
      '${Fmt.date(t).replaceAll('-', '')}-${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}${t.second.toString().padLeft(2, '0')}';

  Future<void> _writeZip(File target) async {
    final json = await _buildBackupJson();
    final encoder = ZipFileEncoder();
    encoder.create(target.path);
    try {
      encoder.addArchiveFile(ArchiveFile.string('backup.json', jsonEncode(json)));
      if (await images.imagesDir.exists()) {
        await for (final f in images.imagesDir.list(followLinks: false)) {
          if (f is File) {
            await encoder.addFile(f, 'images/${p.basename(f.path)}');
          }
        }
      }
    } finally {
      await encoder.close();
    }
  }

  Future<Map<String, dynamic>> _buildBackupJson() async {
    final categories = await repo.getCategories();
    final locations = await repo.getLocations();
    final items = await _allItems();
    final batches = await _allBatches();
    final logs = await repo.getLogs(limit: 1 << 31);
    final repurchases = await _allRepurchases();
    final settings = await repo.getAllSettings();
    return {
      'format': backupFormatId,
      'schemaVersion': backupSchemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'categories': categories.map(_categoryJson).toList(),
      'locations': locations.map(_locationJson).toList(),
      'items': items.map(_itemJson).toList(),
      'batches': batches.map(_batchJson).toList(),
      'inventoryLogs': logs.map(_logJson).toList(),
      'repurchases': repurchases.map(_repurchaseJson).toList(),
      'settings': settings,
    };
  }

  Future<List<Item>> _allItems() async => repo.watchItems().first;

  Future<List<Batch>> _allBatches() async => repo.watchBatches().first;

  Future<List<RepurchaseItem>> _allRepurchases() async => repo.watchRepurchases().first;

  Map<String, dynamic> _categoryJson(Category c) => {
        'id': c.id, 'name': c.name, 'description': c.description,
        'icon': c.icon, 'colorKey': c.colorKey, 'sortOrder': c.sortOrder,
        'isPreset': c.isPreset,
      };

  Map<String, dynamic> _locationJson(StorageLocation l) => {
        'id': l.id, 'name': l.name, 'region': l.region, 'icon': l.icon,
        'capacity': l.capacity, 'sortOrder': l.sortOrder, 'isActive': l.isActive,
      };

  Map<String, dynamic> _itemJson(Item i) => {
        'id': i.id, 'name': i.name, 'spec': i.spec, 'categoryId': i.categoryId,
        'barcode': i.barcode, 'icon': i.icon, 'isConsumable': i.isConsumable,
        'reminderEnabled': i.reminderEnabled, 'lastLocationId': i.lastLocationId,
        'isArchived': i.isArchived,
        'archivedAt': i.archivedAt?.toIso8601String(),
        'createdAt': i.createdAt.toIso8601String(),
        'updatedAt': i.updatedAt.toIso8601String(),
      };

  Map<String, dynamic> _batchJson(Batch b) => {
        'id': b.id, 'itemId': b.itemId,
        'expiryDate': b.expiryDate?.toIso8601String(),
        'openedAt': b.openedAt?.toIso8601String(),
        'openShelfLifeDays': b.openShelfLifeDays,
        'locationId': b.locationId,
        'initialQuantity': b.initialQuantity,
        'remainingQuantity': b.remainingQuantity,
        'unit': b.unit, 'notes': b.notes,
        'purchasePrice': b.purchasePrice,
        'purchaseDate': b.purchaseDate?.toIso8601String(),
        'imagePath': b.imagePath, 'batchLabel': b.batchLabel,
        'createdAt': b.createdAt.toIso8601String(),
      };

  Map<String, dynamic> _logJson(InventoryLog l) => {
        'id': l.id, 'itemId': l.itemId, 'batchId': l.batchId, 'type': l.type,
        'quantity': l.quantity, 'unit': l.unit, 'locationText': l.locationText,
        'source': l.source, 'note': l.note, 'createdAt': l.createdAt.toIso8601String(),
        if (l.deductionsJson != null) 'deductions': jsonDecode(l.deductionsJson!),
      };

  Map<String, dynamic> _repurchaseJson(RepurchaseItem r) =>
      {'id': r.id, 'itemId': r.itemId, 'status': r.status, 'createdAt': r.createdAt.toIso8601String()};

  /// 导出和恢复使用同一套 ZIP 条目 CRC 和数据结构校验。
  Future<bool> _verifyZip(File zip) async {
    try {
      await _readBackup(zip);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _recordSuccess(File file) async {
    final size = await file.length();
    await repo.setSettings({
      SettingKeys.lastBackupAt: DateTime.now().toIso8601String(),
      SettingKeys.lastBackupSize: '$size',
      SettingKeys.lastBackupOk: '1',
      SettingKeys.lastBackupError: '',
    });
  }

  Future<void> _recordFailure(String message) async {
    await repo.setSettings({
      SettingKeys.lastBackupOk: '0',
      SettingKeys.lastBackupError: message,
    });
  }

  /// 失败静默落状态，由界面红色 pill 展示（requirement.md §7.1 失败态）。
  /// 返回本次导出是否成功，供调用方分流提示（避免失败仍 toast 成功）。
  Future<bool> exportBackupSafely({required String kind}) async {
    try {
      await exportBackup(kind: kind);
      return true;
    } on BackupException catch (e) {
      await _recordFailure(e.message);
      return false;
    } catch (e) {
      await _recordFailure('备份失败：$e');
      return false;
    }
  }

  /// 自动备份：每日首次启动补做 + 变更后防抖由 Provider 层调度。
  /// 成功生成本地备份后才触发坚果云跟随推送。
  Future<bool> autoBackupIfNeeded() async {
    final enabled = await repo.getSetting(SettingKeys.autoBackupEnabled);
    if (enabled == '0') return false;
    final last = await repo.getSetting(SettingKeys.lastBackupAt);
    final today = Fmt.date(DateTime.now());
    final lastDay = last == null ? null : Fmt.date(DateTime.tryParse(last) ?? DateTime(0));
    if (lastDay != today) {
      return exportBackupSafely(kind: 'auto');
    }
    return false;
  }

  Future<void> _rollOldBackups() async {
    final keepCount = int.tryParse(await repo.getSetting(SettingKeys.backupKeepCount) ?? '') ??
        SettingDefaults.backupKeepCount;
    if (!await backupDir.exists()) return;
    final backups = (await backupDir.list().toList())
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith('warmpantry_backup_'))
        .toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    for (final f in backups.skip(keepCount)) {
      await f.delete();
    }
  }

  // ============ 恢复 ============

  /// 自动备份和手动导出使用相同的文件名前缀，按所在目录区分来源。
  Future<List<LocalBackup>> listLocalExports() async {
    final snapshots = <LocalBackup>[];
    for (final dir in [backupDir, exportDir]) {
      if (!await dir.exists()) continue;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = p.basename(entry.path);
        if (!name.endsWith('.myitems.zip')) continue;
        final LocalBackupKind kind;
        if (name.startsWith('warmpantry_backup_')) {
          kind = dir == backupDir
              ? LocalBackupKind.automatic
              : LocalBackupKind.manual;
        } else if (dir == exportDir && name.startsWith('warmpantry_pre_restore_')) {
          kind = LocalBackupKind.preRestore;
        } else {
          continue;
        }
        final stat = await entry.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        snapshots.add((
          file: entry,
          modified: stat.modified,
          size: stat.size,
          kind: kind,
        ));
      }
    }
    snapshots.sort((a, b) => b.modified.compareTo(a.modified));
    return snapshots;
  }

  Future<_BackupData> _readBackup(File zip) async {
    final bytes = await zip.readAsBytes();
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final manifest = archive.findFile('backup.json');
      if (manifest == null || !manifest.isFile) {
        throw const BackupException('备份包缺少 backup.json');
      }
      final json = jsonDecode(utf8.decode(manifest.content as List<int>));
      if (json is! Map<String, dynamic> || json['format'] != backupFormatId) {
        throw const BackupException('不是有效的暖仓备份包');
      }
      if (json['schemaVersion'] is! int ||
          json['schemaVersion'] != backupSchemaVersion) {
        throw const BackupException('不支持此备份版本');
      }
      final exportedAt = json['exportedAt'];
      if (exportedAt is! String || DateTime.tryParse(exportedAt) == null) {
        throw const BackupException('备份缺少有效的导出时间');
      }
      List<T> rows<T>(String key, T Function(Map<String, dynamic>) parse) {
        final value = json[key];
        if (value is! List) throw BackupException('备份缺少有效的 $key 数据表');
        final ids = <String>{};
        return value.map((row) {
          if (row is! Map<String, dynamic>) {
            throw BackupException('备份的 $key 数据行无效');
          }
          final id = row['id'];
          if (id is! String || id.isEmpty || !ids.add(id)) {
            throw BackupException('备份的 $key 数据行无效');
          }
          return parse(row);
        }).toList();
      }

      final settings = json['settings'];
      if (settings is! Map<String, dynamic> ||
          settings.values.any((v) => v is! String)) {
        throw const BackupException('备份缺少有效的 settings 设置');
      }
      final photos = <String, ArchiveFile>{};
      for (final entry in archive.files) {
        if (!entry.name.startsWith('images/') || !entry.isFile) continue;
        final name = entry.name.substring('images/'.length);
        if (images.resolve(name) == null || name.contains(':')) {
          throw const BackupException('备份中的照片文件名无效');
        }
        photos[name] = entry;
      }
      final _BackupData data = (
        categories: rows('categories', _categoryFromJson),
        locations: rows('locations', _locationFromJson),
        items: rows('items', _itemFromJson),
        batches: rows('batches', _batchFromJson),
        logs: rows('inventoryLogs', _logFromJson),
        repurchases: rows('repurchases', _repurchaseFromJson),
        settings: Map<String, String>.from(settings),
        draft: _readDraft(settings[SettingKeys.draft] as String?),
        photos: photos,
      );
      final usedPhotos = {
        for (final b in data.batches) b.imagePath.value,
        data.draft?['imageName'],
      };
      for (final name in usedPhotos.whereType<String>()) {
        final photo = photos[name];
        if (photo != null) await _verifyPhoto(name, photo.content as List<int>);
      }
      return data;
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('备份包损坏或数据格式不正确');
    }
  }

  Future<void> _previousRestore = Future.value();

  /// 本地和云端共用同一个恢复队列，前一次清理结束后才处理下一份。
  Future<void> restoreFromZip(File zip) {
    final restore = _previousRestore.then((_) => _restore(zip));
    _previousRestore = restore.catchError((Object _) {});
    return restore;
  }

  Future<void> _restore(File zip) async {
    final data = await _readBackup(zip);
    final draft = data.draft;
    final created = <File>[];
    try {
      await repo.transaction(() async {
        // 留存点与实际覆盖读取同一份本机数据，失败时连备份状态也保持原样。
        await exportBackup(kind: 'pre_restore', record: false);
        final names = await _restorePhotos(data.photos, created);
        final batches = [
          for (final b in data.batches)
            b.copyWith(imagePath: Value(names[b.imagePath.value])),
        ];
        if (draft != null && draft['imageName'] is String) {
          draft['imageName'] = names[draft['imageName']];
          data.settings[SettingKeys.draft] = jsonEncode(draft);
        }
        await repo.replaceAllData(
          categories: data.categories,
          locations: data.locations,
          items: data.items,
          batches: batches,
          logs: data.logs,
          repurchases: data.repurchases,
        );
        await repo.replaceSettings(data.settings);
        await seed.seed(withPresetLocations: true);
      });
    } catch (_) {
      // 旧图片从未覆盖。即使进程中断，新增的无引用文件仍可由孤儿扫描回收。
      for (final file in created) {
        try {
          await file.delete();
        } on FileSystemException {
          // 文件已被清理或暂时被占用，保留原来的恢复错误。
        }
      }
      rethrow;
    }
  }

  Map<String, dynamic>? _readDraft(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final draft = jsonDecode(raw);
      return draft is Map<String, dynamic> ? draft : null;
    } on FormatException {
      // 历史草稿可能无法解析，原设置内容仍保留。
      return null;
    }
  }

  Future<Map<String, String>> _restorePhotos(
      Map<String, ArchiveFile> photos, List<File> created) async {
    final names = <String, String>{};
    if (photos.isEmpty) return names;
    await images.ensureDir();
    for (final entry in photos.entries) {
      final bytes = entry.value.content as List<int>;
      var file = images.resolve(entry.key)!;
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        if (listEquals(await file.readAsBytes(), bytes)) {
          names[entry.key] = entry.key;
          continue;
        }
        // 同名不同内容只能使用新名字，直到事务提交前旧数据库始终能打开原图。
        file = images.resolve('${newId()}${p.extension(entry.key)}')!;
      } else if (type != FileSystemEntityType.notFound) {
        throw BackupException('照片路径已被占用：${entry.key}');
      }
      await file.create(exclusive: true);
      created.add(file);
      await file.writeAsBytes(bytes, flush: true);
      names[entry.key] = p.basename(file.path);
    }
    return names;
  }

  Future<void> _verifyPhoto(String name, List<int> bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(
          bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
          targetWidth: 1,
          targetHeight: 1);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
    } catch (_) {
      throw BackupException('备份中的照片无法读取：$name');
    }
  }

  CategoriesCompanion _categoryFromJson(Map<String, dynamic> j) => CategoriesCompanion(
        id: Value(j['id'] as String),
        name: Value(j['name'] as String),
        description: Value(j['description'] as String?),
        icon: Value(j['icon'] as String?),
        colorKey: Value((j['colorKey'] as String?) ?? 'accent'),
        sortOrder: Value((j['sortOrder'] as num?)?.toInt() ?? 0),
        isPreset: Value((j['isPreset'] as bool?) ?? false),
      );

  StorageLocationsCompanion _locationFromJson(Map<String, dynamic> j) =>
      StorageLocationsCompanion(
        id: Value(j['id'] as String),
        name: Value(j['name'] as String),
        region: Value((j['region'] as String?) ?? '其他区域'),
        icon: Value(j['icon'] as String?),
        capacity: Value((j['capacity'] as num?)?.toInt()),
        sortOrder: Value((j['sortOrder'] as num?)?.toInt() ?? 0),
        isActive: Value((j['isActive'] as bool?) ?? true),
      );

  ItemsCompanion _itemFromJson(Map<String, dynamic> j) => ItemsCompanion(
        id: Value(j['id'] as String),
        name: Value(j['name'] as String),
        spec: Value(j['spec'] as String?),
        categoryId: Value(j['categoryId'] as String),
        barcode: Value(j['barcode'] as String?),
        icon: Value(j['icon'] as String?),
        isConsumable: Value((j['isConsumable'] as bool?) ?? true),
        reminderEnabled: Value((j['reminderEnabled'] as bool?) ?? true),
        lastLocationId: Value(j['lastLocationId'] as String?),
        isArchived: Value((j['isArchived'] as bool?) ?? false),
        archivedAt: Value(_date(j['archivedAt'])),
        createdAt: Value(_date(j['createdAt']) ?? DateTime.now()),
        updatedAt: Value(_date(j['updatedAt']) ?? DateTime.now()),
      );

  BatchesCompanion _batchFromJson(Map<String, dynamic> j) => BatchesCompanion(
        id: Value(j['id'] as String),
        itemId: Value(j['itemId'] as String),
        expiryDate: Value(_date(j['expiryDate'])),
        openedAt: Value(_date(j['openedAt'])),
        openShelfLifeDays: Value((j['openShelfLifeDays'] as num?)?.toInt()),
        locationId: Value(j['locationId'] as String?),
        initialQuantity: Value((j['initialQuantity'] as num?)?.toDouble() ?? 1),
        remainingQuantity: Value((j['remainingQuantity'] as num?)?.toDouble() ?? 1),
        unit: Value((j['unit'] as String?) ?? '件'),
        notes: Value(j['notes'] as String?),
        purchasePrice: Value((j['purchasePrice'] as num?)?.toDouble()),
        purchaseDate: Value(_date(j['purchaseDate'])),
        imagePath: Value(j['imagePath'] as String?),
        batchLabel: Value((j['batchLabel'] as String?) ?? ''),
        createdAt: Value(_date(j['createdAt']) ?? DateTime.now()),
      );

  InventoryLogsCompanion _logFromJson(Map<String, dynamic> j) => InventoryLogsCompanion(
        id: Value(j['id'] as String),
        itemId: Value(j['itemId'] as String),
        batchId: Value(j['batchId'] as String?),
        type: Value((j['type'] as String?) ?? 'adjust'),
        quantity: Value((j['quantity'] as num?)?.toDouble() ?? 0),
        unit: Value((j['unit'] as String?) ?? '件'),
        locationText: Value(j['locationText'] as String?),
        source: Value((j['source'] as String?) ?? ''),
        note: Value(j['note'] as String?),
        deductionsJson: Value(j['deductions'] == null
            ? null
            : jsonEncode(ConsumeReceipt.fromJson(j['deductions'],
                quantity: (j['quantity'] as num).toDouble()).toJson())),
        createdAt: Value(_date(j['createdAt']) ?? DateTime.now()),
      );

  RepurchaseItemsCompanion _repurchaseFromJson(Map<String, dynamic> j) =>
      RepurchaseItemsCompanion(
        id: Value(j['id'] as String),
        itemId: Value(j['itemId'] as String),
        status: Value((j['status'] as String?) ?? '待购'),
        createdAt: Value(_date(j['createdAt']) ?? DateTime.now()),
      );

  DateTime? _date(dynamic v) => v == null ? null : DateTime.parse(v as String);

  // ============ 存储占用概览（requirement.md §5.11） ============

  Future<({int db, int images, int backups, int cache})> storageUsage() async {
    Future<int> fileWithSidecars(File f) async {
      var total = 0;
      for (final suffix in ['', '-wal', '-shm']) {
        final s = File('${f.path}$suffix');
        if (await s.exists()) total += await s.length();
      }
      return total;
    }

    final dbBytes = await fileWithSidecars(dbFile);
    final imagesBytes = await images.imagesBytes();
    final backupsBytes = await images.dirSize(backupDir);
    final cacheBytes = await images.dirSize(cacheDir);
    return (db: dbBytes, images: imagesBytes, backups: backupsBytes, cache: cacheBytes);
  }

  Future<void> clearCache() async {
    if (!await cacheDir.exists()) return;
    await for (final f in cacheDir.list(recursive: true, followLinks: false)) {
      try {
        if (f is File) await f.delete();
      } catch (_) {
        // 单个缓存文件占用时跳过，不阻断整体清理
      }
    }
  }
}

class BackupException implements Exception {
  final String message;
  const BackupException(this.message);
  @override
  String toString() => message;
}
