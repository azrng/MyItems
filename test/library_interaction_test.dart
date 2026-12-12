import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/core/utils/formatters.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/models/view_models.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/features/editor/editor_page.dart';
import 'package:warmpantry/features/library/library_page.dart';
import 'package:warmpantry/features/library/library_state.dart';
import 'package:warmpantry/features/library/library_widgets.dart';
import 'package:warmpantry/providers/core_providers.dart';
import 'package:warmpantry/providers/inventory_providers.dart';

final _milk = Item(
  id: 'milk',
  name: '鲜牛奶',
  categoryId: 'food',
  isConsumable: true,
  reminderEnabled: true,
  isArchived: false,
  createdAt: DateTime(2025, 1, 1),
  updatedAt: DateTime(2025, 1, 1),
);

Batch _batch(DateTime expiry) => Batch(
      id: 'batch',
      itemId: _milk.id,
      expiryDate: expiry,
      locationId: 'fridge',
      initialQuantity: 3,
      remainingQuantity: 3,
      unit: '盒',
      batchLabel: 'B1',
      createdAt: _milk.createdAt,
    );

class _EditRepository extends Fake implements InventoryRepository {
  _EditRepository(this.batch);
  final Batch batch;

  @override
  Future<Item?> getItem(String id) async => _milk;

  @override
  Future<List<Batch>> getBatchesOfItems(List<String> itemIds) async => [batch];
}

const _otherCategory = Category(
  id: 'other',
  name: '日用',
  colorKey: 'olive',
  sortOrder: 1,
  isPreset: false,
);

const _cupboard = StorageLocation(
  id: 'cupboard',
  name: '储物柜',
  region: '室内',
  sortOrder: 1,
  isActive: true,
);

Future<ProviderContainer> _pumpPage(
  WidgetTester tester,
  Widget page, {
  List<Override> overrides = const [],
  double width = 390,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    categoriesProvider.overrideWith((_) => Stream.value([_otherCategory])),
    locationsProvider.overrideWith((_) => Stream.value([_cupboard])),
    expiryTemplateByCategoryProvider.overrideWithValue({}),
    ...overrides,
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(theme: AppTheme.light(), home: page),
  ));
  await tester.pump();
  return container;
}

void main() {
  final milkView = ViewComposer.composeItem(
    item: _milk,
    allBatches: [_batch(DateTime(2027, 1, 1))],
    now: DateTime(2026, 1, 1),
    warningDays: 3,
    lowRemainingPercent: 25,
  )!;

  testWidgets('筛到空分类时可一键恢复物品，保留排序', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final container = await _pumpPage(tester, const LibraryPage(), overrides: [
      activeViewsProvider.overrideWithValue([milkView]),
    ]);
    await tester.tap(find.text('到期时间 ↑'));
    await tester.tap(find.text('日用 0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('没有匹配的物品'), findsOneWidget);
    expect(find.text('去添加物品'), findsNothing);

    container.read(selectedLocationProvider.notifier).state = 'cupboard';
    await tester.enterText(find.byType(TextField), '面包');
    await tester.pump();
    await tester.tap(find.text('清除筛选'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('鲜牛奶'), findsOneWidget);
    expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text, '');
    expect(container.read(selectedCategoryProvider), isNull);
    expect(container.read(selectedLocationProvider), isNull);
    expect(container.read(sortModeProvider), 1);
  });

  testWidgets('选择无物品的位置后，清除搜索词保留位置，清除筛选恢复物品', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final container = await _pumpPage(tester, const LibraryPage(), overrides: [
      activeViewsProvider.overrideWithValue([milkView]),
    ]);
    await tester.tap(find.text('全部位置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('储物柜'));
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的物品'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '面包');
    await tester.pump();
    await tester.tap(find.byTooltip('清除搜索词'));
    await tester.pump();
    expect(container.read(searchQueryProvider), isEmpty);
    expect(container.read(selectedLocationProvider), _cupboard.id);
    expect(find.text('没有匹配的物品'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('鲜牛奶'), findsOneWidget);
  });

  testWidgets('首次空库仍可添加第一件，空白关键词不算筛选', (tester) async {
    await _pumpPage(tester, const LibraryPage(), overrides: [
      activeViewsProvider.overrideWithValue([]),
    ]);
    await tester.enterText(find.byType(TextField), '  ');
    await tester.pump();
    expect(find.text('去添加物品'), findsOneWidget);
  });

  testWidgets('长按进入多选后，原加减按钮区域只切换勾选', (tester) async {
    final container =
        await _pumpPage(tester, const LibraryPage(), width: 320, overrides: [
      activeViewsProvider.overrideWithValue([milkView]),
    ]);
    await tester.pump(const Duration(milliseconds: 400));
    final minus = tester.getCenter(find.byIcon(Icons.remove_rounded));
    final plus = tester.getCenter(find.byIcon(Icons.add_rounded));
    await tester.longPress(find.text('鲜牛奶'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(selectedIdsProvider), {_milk.id});
    expect(find.byIcon(Icons.remove_rounded), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    await tester.tapAt(minus);
    await tester.pump();
    expect(container.read(selectedIdsProvider), isEmpty);
    await tester.tapAt(plus);
    await tester.pump();
    expect(container.read(selectedIdsProvider), {_milk.id});
    await tester.tap(find.byTooltip('取消多选'));
    await tester.pump();
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
  });

  testWidgets('编辑过期批次时日历定位到原到期日，取消后保留日期', (tester) async {
    final expiry = DateUtils.addDaysToDate(DateTime.now(), -30);
    await _pumpPage(tester, EditorPage(editItemId: _milk.id), overrides: [
      inventoryRepositoryProvider
          .overrideWithValue(_EditRepository(_batch(expiry))),
    ]);
    final date = find.text(Fmt.date(expiry));
    await tester.scrollUntilVisible(date, 240,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(date);
    await tester.pumpAndSettle();
    final dialog =
        tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(dialog.initialDate, expiry);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(date, findsOneWidget);
  });

  for (final days in [-30, 4000]) {
    testWidgets('快捷入库可打开超出默认范围的日期（距今 $days 天）', (tester) async {
      final expiry = DateUtils.addDaysToDate(DateTime.now(), days);
      await _pumpPage(
          tester,
          Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      onPressed: () => showQuickIntakeSheet(context,
                          item: _milk, primary: _batch(expiry)),
                      child: const Text('再次入库'),
                    )),
          ));
      await tester.tap(find.text('再次入库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(Fmt.date(expiry)));
      await tester.pumpAndSettle();
      final dialog =
          tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
      expect(dialog.initialDate, expiry);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text(Fmt.date(expiry)), findsOneWidget);
    });
  }
}
