import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/data/services/backup_service.dart';
import 'package:warmpantry/features/backup/backup_page.dart';
import 'package:warmpantry/features/backup/save_backup_file.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/settings_provider.dart';

class _ExportFile extends Fake implements File {
  _ExportFile([this.path = 'private/warmpantry_backup_test.myitems.zip']);

  @override
  final String path;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList([80, 75, 3, 4]);
}

class _Picker extends FilePicker {
  String? destination;
  PlatformFile? picked;
  Object? error;
  String? suggestedName;
  Uint8List? receivedBytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      picked == null ? null : FilePickerResult([picked!]);

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    suggestedName = fileName;
    receivedBytes = bytes;
    if (error != null) throw error!;
    return destination;
  }
}

class _BackupActions extends Fake implements InventoryActions {
  final snapshots = <LocalBackup>[];
  File? restored;
  int exportCount = 0;

  @override
  Future<File> exportNow() async {
    exportCount++;
    return _ExportFile();
  }

  @override
  Future<({int db, int images, int backups, int cache})> storageUsage() async =>
      (db: 0, images: 0, backups: 0, cache: 0);

  @override
  Future<List<LocalBackup>> listLocalExports() async => snapshots;

  @override
  Future<bool> runAutoBackupNow() async {
    snapshots.add((
      file: File('backups/warmpantry_backup_test.myitems.zip'),
      modified: DateTime(2026, 12, 12, 14, 30),
      size: 512,
      kind: LocalBackupKind.automatic,
    ));
    return true;
  }

  @override
  Future<void> restore(File zip) async => restored = zip;
}

Future<void> _open(WidgetTester tester, _BackupActions actions,
    {ThemeData? theme}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      inventoryActionsProvider.overrideWithValue(actions),
      settingsSeedProvider.overrideWithValue(const SettingsState()),
    ],
    child:
        MaterialApp(theme: theme ?? AppTheme.light(), home: const BackupPage()),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  if (button.evaluate().isEmpty) {
    await tester.scrollUntilVisible(button, 180,
        scrollable: find.byType(Scrollable).first);
  } else {
    await tester.ensureVisible(button);
  }
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  const export = '完整备份（ZIP · 数据 + 图片）';
  const history = '查看本机备份';
  late _Picker picker;

  setUp(() {
    picker = _Picker();
    FilePicker.platform = picker;
  });

  testWidgets('完整备份将 ZIP 字节交给系统保存并显示用户选择的文件名', (tester) async {
    picker.destination = '/somewhere/我的暖仓.zip';
    await _open(tester, _BackupActions());
    await _tap(tester, export);
    expect(picker.suggestedName, 'warmpantry_backup_test.myitems.zip');
    expect(picker.receivedBytes, [80, 75, 3, 4]);
    expect(find.text('已保存：我的暖仓.zip'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('取消保存与保存失败各自给出反馈', (tester) async {
    await _open(tester, _BackupActions());
    await _tap(tester, export);
    expect(find.text('已取消保存'), findsOneWidget);
    picker.error = const FileSystemException('空间不足');
    await _tap(tester, export);
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('空间不足'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('已有恢复前快照可选择，只有确认覆盖才调用恢复', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final selected =
        File('exports/warmpantry_pre_restore_20260820-120000.myitems.zip');
    final actions = _BackupActions()
      ..snapshots.add((
        file: selected,
        modified: DateTime(2026, 8, 20, 12),
        size: 512,
        kind: LocalBackupKind.preRestore,
      ));
    await _open(tester, actions, theme: AppTheme.dark());
    await _tap(tester, history);
    expect(find.textContaining('恢复前备份'), findsOneWidget);
    expect(find.textContaining('2026-08-20 12:00:00'), findsOneWidget);
    await _tap(tester, '恢复');
    expect(
        find.textContaining(
            'warmpantry_pre_restore_20260820-120000.myitems.zip'),
        findsOneWidget);
    expect(actions.restored, isNull);
    await _tap(tester, '再想想');
    expect(actions.restored, isNull);
    await _tap(tester, history);
    await _tap(tester, '恢复');
    await _tap(tester, '覆盖恢复');
    expect(actions.restored, same(selected));
    expect(find.text('恢复完成，数据已覆盖'), findsOneWidget);
  });

  testWidgets('立即备份后可以在本机列表找到并确认恢复自动备份', (tester) async {
    final actions = _BackupActions();
    await _open(tester, actions);
    await _tap(tester, '立即备份');
    await _tap(tester, history);
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.text('自动备份')),
        findsOneWidget);
    await _tap(tester, '恢复');
    expect(actions.restored, isNull);
    await _tap(tester, '覆盖恢复');
    expect(actions.restored, same(actions.snapshots.single.file));
  });

  testWidgets('没有本机备份时说明何时生成', (tester) async {
    await _open(tester, _BackupActions());
    await _tap(tester, history);
    expect(find.text('暂无本机备份，点击「立即备份」即可创建'), findsOneWidget);
  });

  testWidgets('旧版私有目录留下的手动备份可直接另存', (tester) async {
    final savedFile =
        _ExportFile('exports/warmpantry_backup_20260828-093412.myitems.zip');
    final actions = _BackupActions()
      ..snapshots.add((
        file: savedFile,
        kind: LocalBackupKind.manual,
        modified: DateTime(2026, 8, 28, 9, 34, 12),
        size: 4
      ));
    picker.destination = '/somewhere/已找回.zip';
    await _open(tester, actions);
    await _tap(tester, history);
    expect(find.textContaining('手动导出'), findsOneWidget);
    await _tap(tester, '另存为');
    expect(actions.exportCount, 0);
    expect(actions.restored, isNull);
    expect(picker.suggestedName, p.basename(savedFile.path));
    expect(picker.receivedBytes, [80, 75, 3, 4]);
    expect(find.text('已保存：已找回.zip'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('外部文件选择取消保持数据，选中后显示原文件名再确认', (tester) async {
    const openFile = '从备份文件恢复';
    final actions = _BackupActions();
    await _open(tester, actions);
    await _tap(tester, openFile);
    expect(actions.restored, isNull);
    expect(find.text('覆盖恢复'), findsNothing);
    picker.picked =
        PlatformFile(name: '家中库存.zip', path: 'cache/picked.zip', size: 12);
    await _tap(tester, openFile);
    expect(find.textContaining('家中库存.zip'), findsOneWidget);
    expect(actions.restored, isNull);
    await _tap(tester, '覆盖恢复');
    expect(actions.restored?.path, 'cache/picked.zip');
  });

  group('桌面另存为', () {
    late Directory working;
    late File source;
    late File destination;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      working = await Directory.systemTemp.createTemp('warm-pantry-save-test');
      source = File(p.join(working.path, 'source.zip'));
      await source.writeAsBytes([80, 75, 3, 4]);
      destination = File(p.join(working.path, 'chosen.zip'));
      picker.destination = destination.path;
    });
    tearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      await working.delete(recursive: true);
    });

    test('文件选择器只给路径时也会写出完整文件', () async {
      await destination.writeAsString('旧版本');
      expect(await saveBackupFile(source), destination.path);
      expect(picker.receivedBytes, isNull);
      expect(await destination.readAsBytes(), await source.readAsBytes());
    });

    test('保存到原备份路径时保留源文件', () async {
      picker.destination = source.path;
      expect(await saveBackupFile(source), source.path);
      expect(await source.readAsBytes(), [80, 75, 3, 4]);
    });

    test('复制失败不损坏被选中的旧文件', () async {
      await source.delete();
      await destination.writeAsString('原内容');
      await expectLater(
          saveBackupFile(source), throwsA(isA<FileSystemException>()));
      expect(await destination.readAsString(), '原内容');
      expect(await working.list().length, 1);
    });
  });
}
