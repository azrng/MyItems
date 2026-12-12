import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:warmpantry/core/constants/app_constants.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/models/view_models.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/features/editor/editor_page.dart';
import 'package:warmpantry/features/item_detail/item_detail_page.dart';
import 'package:warmpantry/features/library/library_page.dart';
import 'package:warmpantry/features/library/library_state.dart';
import 'package:warmpantry/features/library/library_widgets.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/core_providers.dart';
import 'package:warmpantry/providers/inventory_providers.dart';
import 'package:warmpantry/providers/settings_provider.dart';
import 'package:warmpantry/widgets/common.dart';

final day = DateTime(2026, 1, 1);
const place = StorageLocation(
    id: 'cupboard',
    name: '厨房靠阳台第三层备用食品储物柜',
    region: '厨房',
    sortOrder: 1,
    isActive: true);
const category = Category(
    id: 'food', name: '食品', colorKey: 'olive', sortOrder: 1, isPreset: true);
final milk = Item(
    id: 'milk',
    name: '牛奶',
    categoryId: 'food',
    isConsumable: true,
    reminderEnabled: true,
    isArchived: false,
    createdAt: day,
    updatedAt: day);
final batch = Batch(
    id: 'batch',
    itemId: 'milk',
    initialQuantity: 3,
    remainingQuantity: 3,
    unit: '盒',
    batchLabel: 'B1',
    locationId: place.id,
    createdAt: day);
final view = ViewComposer.composeItem(
    item: milk,
    allBatches: [batch],
    now: day,
    warningDays: 3,
    lowRemainingPercent: 25)!;

class MemoryRepo extends Fake implements InventoryRepository {
  @override
  Future<T> transaction<T>(Future<T> Function() action) => action();
  @override
  Future<List<String>> pendingDeleteIds() async =>
      (settings[SettingKeys.pendingDeletes] ?? '')
          .split(',')
          .where((id) => id.isNotEmpty)
          .toList();
  final settings = <String, String>{};
  final removed = <String>[];
  @override
  Future<Item?> getItem(String id) async => id == milk.id ? milk : null;
  Batch storedBatch = batch;
  @override
  Future<List<Batch>> getBatchesOfItems(List<String> ids) async =>
      ids.contains(milk.id) ? [storedBatch] : [];
  @override
  Future<String?> getSetting(String key) async => settings[key];
  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<void> deleteItemsAndBatches(List<String> ids) async {
    removed.addAll(ids);
  }
}

class RecordedActions extends Fake implements InventoryActions {
  bool same = false;
  List<Item> matches = [];
  int saves = 0;
  bool succeed = false;
  String? attachedTo;
  DateTime? savedExpiry;
  final deleted = <String>[];
  final undone = <String>[];
  @override
  Future<void> deleteItems(List<String> ids) async {
    deleted.addAll(ids);
  }

  @override
  Future<void> undoDeleteItems(List<String> ids) async {
    undone.addAll(ids);
  }

  @override
  Future<List<Item>> findSameName(String name) async => same ? [milk] : matches;
  @override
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
    saves++;
    attachedTo = existingItemId;
    savedExpiry = expiryDate;
    return succeed ? Success<Item>(milk) : const Failure<Item>('测试写入失败');
  }
}

List<Override> overrides(MemoryRepo repo, {RecordedActions? actions}) => [
      inventoryRepositoryProvider.overrideWithValue(repo),
      if (actions != null) inventoryActionsProvider.overrideWithValue(actions),
      settingsSeedProvider.overrideWithValue(const SettingsState(
          autoBackupEnabled: false, dailySummaryEnabled: false)),
      categoriesProvider.overrideWith((_) => Stream.value([category])),
      locationsProvider.overrideWith((_) => Stream.value([place])),
      batchesProvider.overrideWith((_) => Stream.value([batch])),
      itemsProvider.overrideWith((_) => Stream.value([milk])),
      libraryViewsProvider.overrideWithValue([view]),
      activeViewsProvider.overrideWithValue([view]),
      expiryTemplateByCategoryProvider.overrideWithValue({}),
    ];

void screen(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

Future<void> editor(
    WidgetTester tester, MemoryRepo repo, RecordedActions actions,
    {bool repurchase = false}) async {
  screen(tester, 390);
  final router = GoRouter(routes: [
    GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
                body: TextButton(
              onPressed: () =>
                  context.push('/editor', extra: repurchase ? milk.id : null),
              child: const Text('打开录入'),
            ))),
    GoRoute(path: '/editor', builder: (_, __) => const EditorPage()),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
      overrides: overrides(repo, actions: actions),
      child:
          MaterialApp.router(theme: AppTheme.light(), routerConfig: router)));
  await tester.pumpAndSettle();
  await tester.tap(find.text('打开录入'));
  await tester.pumpAndSettle();
}

String draft(String name) => jsonEncode({
      'name': name,
      'categoryId': category.id,
      'locationId': place.id,
      'qty': 1,
      'unit': '盒'
    });

void main() {
  testWidgets('多选删除后退出操作条仍可撤销', (tester) async {
    screen(tester, 390);
    final actions = RecordedActions();
    await tester.pumpWidget(ProviderScope(
        overrides: overrides(MemoryRepo(), actions: actions),
        child:
            MaterialApp(theme: AppTheme.light(), home: const LibraryPage())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('牛奶'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(actions.deleted, ['milk']);
    expect(find.text('已移出 1 件物品'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(actions.undone, ['milk']);
  });

  testWidgets('连续删除时各有五秒，撤销后重新删除也有完整窗口', (tester) async {
    final repo = MemoryRepo();
    final container = ProviderContainer(overrides: overrides(repo));
    addTearDown(container.dispose);
    final actions = container.read(inventoryActionsProvider);
    await actions.deleteItems(['A']);
    await tester.pump(const Duration(seconds: 3));
    await actions.deleteItems(['B']);
    expect(repo.removed, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(repo.removed, ['A']);
    await actions.undoDeleteItems(['B']);
    await tester.pump(const Duration(seconds: 1));
    await actions.deleteItems(['B']);
    await tester.pump(const Duration(seconds: 2));
    expect(repo.removed, ['A']);
    await tester.pump(const Duration(seconds: 3));
    expect(repo.removed, ['A', 'B']);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('同名物品可独立入库或挂到已有物品', (tester) async {
    final repo = MemoryRepo()..settings[SettingKeys.draft] = draft('牛奶');
    final actions = RecordedActions()..same = true;
    await editor(tester, repo, actions);
    await tester.tap(find.text('加入库存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(actions.saves, 0);
    await tester.tap(find.text('加入库存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('作为新物品'));
    await tester.pumpAndSettle();
    expect(actions.saves, 1);
    expect(actions.attachedTo, isNull);
    expect(find.text('添加物品'), findsOneWidget);
    await tester.tap(find.text('加入库存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('挂到它名下'));
    await tester.pumpAndSettle();
    expect(actions.saves, 2);
    expect(actions.attachedTo, milk.id);
  });

  testWidgets('小屏大字输入时给键盘和名称留出空间，关闭键盘恢复提交区', (tester) async {
    await editor(tester, MemoryRepo(), RecordedActions());
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = const Size(320, 480);
    await tester.pumpAndSettle();
    final name = find.byType(TextField).first;
    await tester.enterText(name, '牛奶');
    tester.view.viewInsets = const FakeViewPadding(bottom: 246);
    await tester.pumpAndSettle();
    expect(find.text('加入库存'), findsNothing);
    expect(tester.getBottomLeft(name).dy, lessThanOrEqualTo(234));
    expect(name.hitTestable(), findsOneWidget);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('加入库存').hitTestable(), findsOneWidget);
    expect(find.text('牛奶'), findsOneWidget);
  });

  testWidgets('多条同名物品按用户点选的规格挂批次', (tester) async {
    final repo = MemoryRepo()..settings[SettingKeys.draft] = draft('牛奶');
    final actions = RecordedActions()
      ..matches = [
        milk.copyWith(spec: const Value('500g')),
        milk.copyWith(id: 'large', spec: const Value('1L')),
      ];
    await editor(tester, repo, actions);
    await tester.tap(find.text('加入库存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('牛奶 · 500g'), findsOneWidget);
    await tester.tap(find.textContaining('1L'));
    await tester.pumpAndSettle();
    expect(actions.attachedTo, 'large');
  });

  for (final emptyName in [true, false]) {
    testWidgets(emptyName ? '滚到底部后提交定位空名称' : '无效单价保留在表单中提示', (tester) async {
      final repo = MemoryRepo()
        ..settings[SettingKeys.draft] = draft(emptyName ? '' : '牛奶');
      final actions = RecordedActions();
      await editor(tester, repo, actions);
      tester.view.physicalSize = const Size(320, 480);
      await tester.pumpAndSettle();
      final price = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '¥ 选填');
      await tester.scrollUntilVisible(price, 180,
          scrollable: find.byType(Scrollable).first);
      if (!emptyName) await tester.enterText(price, '12..5');
      await tester.tap(find.text('加入库存'));
      await tester.pumpAndSettle();
      expect(actions.saves, 0);
      expect(find.text(emptyName ? '名称不能为空' : '请输入有效的非负单价').hitTestable(),
          findsOneWidget);
    });
  }

  testWidgets('入库失败保留草稿', (tester) async {
    final repo = MemoryRepo()..settings[SettingKeys.draft] = draft('红茶草稿');
    final actions = RecordedActions();
    await editor(tester, repo, actions);
    await tester.tap(find.text('加入库存'));
    await tester.pumpAndSettle();
    expect(find.text('测试写入失败'), findsOneWidget);
    expect(actions.saves, 1);
    expect(repo.settings[SettingKeys.draft], draft('红茶草稿'));
  });

  testWidgets('回购预填所选物品，成功后保留其他草稿', (tester) async {
    final repo = MemoryRepo()
      ..settings[SettingKeys.draft] = draft('红茶草稿')
      ..storedBatch = batch.copyWith(expiryDate: Value(DateTime(2020, 1, 15)));
    final actions = RecordedActions()..succeed = true;
    await editor(tester, repo, actions, repurchase: true);
    expect(find.text('牛奶'), findsOneWidget);
    await tester.tap(find.text('加入库存'));
    await tester.pumpAndSettle();
    expect(actions.saves, 1);
    expect(actions.savedExpiry, isNull);
    expect(repo.settings[SettingKeys.draft], draft('红茶草稿'));
  });

  testWidgets('草稿恢复单价和备注', (tester) async {
    final repo = MemoryRepo()..settings[SettingKeys.draft] = draft('燕麦');
    await editor(tester, repo, RecordedActions());
    Finder field(String hint) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == hint);
    final price = field('¥ 选填');
    final note = field('如 已开封，开封后 4 天内吃完');
    await tester.scrollUntilVisible(price, 180,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(price, '26.5');
    await tester.scrollUntilVisible(note, 150,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(note, '周六开封');
    await tester.tap(find.text('存草稿'));
    await tester.pumpAndSettle();
    expect(find.text('草稿已保存，下次进入自动恢复'), findsOneWidget);
    GoRouter.of(tester.element(find.text('存草稿'))).go('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开录入'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(price, 180,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<TextField>(price).controller!.text, '26.5');
    await tester.scrollUntilVisible(note, 150,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<TextField>(note).controller!.text, '周六开封');
  });

  testWidgets('320 dp 和 1.3 倍字号下可清除长位置筛选并排序', (tester) async {
    screen(tester, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          ...overrides(MemoryRepo()),
          selectedLocationProvider.overrideWith((_) => place.id),
        ],
        child: MaterialApp(
            theme: AppTheme.light(), home: const Scaffold(body: FilterRow()))));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('到期时间 ↑'));
    await tester.pump();
    expect(find.text('添加时间 ↓'), findsOneWidget);
    await tester.tap(find.byTooltip('清除位置筛选'));
    await tester.pump();
    expect(find.text('全部位置'), findsOneWidget);
    await tester.tap(find.text('添加时间 ↓'));
    await tester.pump();
    expect(find.text('到期时间 ↑'), findsOneWidget);
  });

  testWidgets('详情使用标准返回按钮与至少 48 dp 点击范围', (tester) async {
    screen(tester, 390);
    await tester.pumpWidget(ProviderScope(
        overrides: overrides(MemoryRepo()),
        child: MaterialApp(
            theme: AppTheme.light(), home: ItemDetailPage(itemId: milk.id))));
    await tester.pumpAndSettle();
    final back = find.byType(AppBackButton);
    expect(tester.getSize(back).shortestSide, greaterThanOrEqualTo(48));
    expect(
        find.byTooltip(
            MaterialLocalizations.of(tester.element(back)).backButtonTooltip),
        findsOneWidget);
  });
}
