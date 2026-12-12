import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/models/view_models.dart';
import 'package:warmpantry/features/archive/archive_page.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/inventory_providers.dart';

const cleaning = Category(
    id: 'random-seed-id',
    name: '日用清洁',
    sortOrder: 5,
    colorKey: 'teal',
    isPreset: true);
const renamedCleaning = Category(
    id: 'older-id',
    name: '家务用品',
    description: '洗衣 / 厨卫清洁用品',
    sortOrder: 7,
    colorKey: 'rose',
    isPreset: true);
const food = Category(
    id: 'restored-id',
    name: '食品食材',
    sortOrder: 1,
    colorKey: 'olive',
    isPreset: true);
const other = Category(
    id: 'custom',
    name: '食品包装',
    sortOrder: 2,
    colorKey: 'gold',
    isPreset: false);
final day = DateTime(2026, 8, 26);

LibraryItemView archivedItem(String id, String name, Category category) =>
    ViewComposer.composeItem(
      item: Item(
          id: id,
          name: name,
          categoryId: category.id,
          isConsumable: true,
          reminderEnabled: true,
          isArchived: true,
          archivedAt: day,
          createdAt: day,
          updatedAt: day),
      category: category,
      allBatches: [],
      now: day,
      warningDays: 3,
      lowRemainingPercent: 25,
    )!;

class ArchiveActions extends Fake implements InventoryActions {
  String? addedId;
  String? toggledId;

  @override
  Future<void> addToRepurchase(String itemId) async => addedId = itemId;

  @override
  Future<void> toggleRepurchase(RepurchaseItem item) async =>
      toggledId = item.id;
}

Future<ArchiveActions> pumpArchive(
  WidgetTester tester, {
  List<LibraryItemView>? views,
  Map<String, RepurchaseItem> repurchases = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 730);
  addTearDown(tester.view.reset);
  final actions = ArchiveActions();
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => const ArchivePage()),
    GoRoute(
        path: '/editor',
        builder: (_, state) => Scaffold(body: Text('录入 ${state.extra}'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      inventoryActionsProvider.overrideWithValue(actions),
      categoriesProvider.overrideWith(
          (_) => Stream.value([other, food, cleaning, renamedCleaning])),
      archivedViewsProvider.overrideWithValue(views ??
          [
            archivedItem('wash', '家用浓缩洗衣液', cleaning),
            archivedItem('rice', '大米', food),
            archivedItem('bag', '收纳袋', other),
            archivedItem('sponge', '清洁海绵', renamedCleaning),
          ]),
      repurchaseByItemProvider.overrideWithValue(repurchases),
    ],
    child: MaterialApp.router(
      theme: AppTheme.light(),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(1.3),
          disableAnimations: true,
        ),
        child: child!,
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return actions;
}

void main() {
  testWidgets('归档快捷分类精确匹配食品与日化，缺失药品分类时可清除筛选', (tester) async {
    await pumpArchive(tester);
    await tester.tap(find.text('食品'));
    await tester.pumpAndSettle();
    expect(find.text('大米'), findsOneWidget);
    expect(find.text('收纳袋'), findsNothing);
    await tester.tap(find.text('日化'));
    await tester.pumpAndSettle();
    expect(find.text('家用浓缩洗衣液'), findsOneWidget);
    expect(find.text('清洁海绵'), findsOneWidget);
    expect(find.text('大米'), findsNothing);
    await tester.ensureVisible(find.text('药品'));
    await tester.tap(find.text('药品'));
    await tester.pumpAndSettle();
    expect(find.text('家用浓缩洗衣液'), findsNothing);
    expect(find.text('还没有用完的物品'), findsNothing);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('家用浓缩洗衣液'), findsOneWidget);
    expect(find.text('大米'), findsOneWidget);
    expect(find.text('收纳袋'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('归档库为空时保留首次使用提示', (tester) async {
    await pumpArchive(tester, views: []);
    expect(find.text('还没有用完的物品'), findsOneWidget);
    expect(find.text('清除筛选'), findsNothing);
  });

  testWidgets('320dp 大字下筛选与回购按钮通报状态，点击热区边缘可操作', (tester) async {
    final actions = await pumpArchive(tester, repurchases: {
      'wash': RepurchaseItem(
          id: 'cart', itemId: 'wash', status: '已在购物车', createdAt: day),
    });
    Future<void> tapEdge(String label) async {
      final target = find.bySemanticsLabel(label);
      await tester.ensureVisible(target);
      final node = tester.getSemantics(target);
      expect(node.flagsCollection.isButton, isTrue, reason: label);
      expect(node.rect.shortestSide,
          greaterThanOrEqualTo(kMinInteractiveDimension),
          reason: label);
      final origin =
          tester.getCenter(target) - node.rect.size.center(Offset.zero);
      await tester.tapAt(origin + const Offset(3, 3));
      await tester.pumpAndSettle();
    }

    await tapEdge('日化');
    expect(tester.getSemantics(find.text('日化')).flagsCollection.isSelected,
        Tristate.isTrue);
    expect(tester.getSemantics(find.text('食品')).flagsCollection.isSelected,
        Tristate.isFalse);
    await tapEdge('家用浓缩洗衣液，移出购物车');
    expect(actions.toggledId, 'cart');
    await tapEdge('食品');
    await tapEdge('大米，再买一次');
    expect(actions.addedId, 'rice');
    expect(find.text('录入 rice'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
