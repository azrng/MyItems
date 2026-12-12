import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/core/utils/result.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/models/view_models.dart';
import 'package:warmpantry/features/consume/consume_page.dart';
import 'package:warmpantry/features/home/home_widgets.dart';
import 'package:warmpantry/features/item_detail/item_detail_page.dart';
import 'package:warmpantry/features/library/library_widgets.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/inventory_providers.dart';

final today = DateTime(2026, 12, 12);
final item = Item(
  id: 'milk',
  name: '牛奶',
  categoryId: 'food',
  isConsumable: true,
  reminderEnabled: true,
  isArchived: false,
  createdAt: today,
  updatedAt: today,
);

Batch batch(String unit, double remaining, double initial, int day) => Batch(
      id: 'b$day',
      itemId: item.id,
      createdAt: today,
      expiryDate: today.add(Duration(days: day)),
      unit: unit,
      remainingQuantity: remaining,
      initialQuantity: initial,
      batchLabel: 'B$day',
      locationId: day == 1 ? 'kitchen' : null,
    );

final bottles = batch('瓶', 1, 5, 1);
final millilitres = batch('ml', 500, 500, 2);
final view = ViewComposer.composeItem(
  item: item,
  allBatches: [millilitres, bottles],
  now: today,
  warningDays: 3,
  lowRemainingPercent: 25,
)!;

typedef Receipt = ({String? logId, double qty});

class _Actions extends Fake implements InventoryActions {
  final calls = <({double qty, String? unit, String? batch, String? note})>[];
  final replies = <Completer<Result<Receipt?>>>[];

  @override
  Future<Result<Receipt?>> consume(
      {required String itemId,
      required double quantity,
      required String source,
      String? unit,
      String? batchId,
      String? note}) {
    calls.add((qty: quantity, unit: unit, batch: batchId, note: note));
    final reply = Completer<Result<Receipt?>>();
    replies.add(reply);
    return reply.future;
  }
}

Future<void> _pump(WidgetTester tester, _Actions actions, Widget child) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 760);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      inventoryActionsProvider.overrideWithValue(actions),
      libraryViewsProvider.overrideWithValue([view]),
      batchesProvider.overrideWith((_) => Stream.value([bottles, millilitres])),
      locationsProvider.overrideWith((_) => Stream.value([])),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.3)),
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: child)),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('同单位汇总，不同单位分别计算低余量与百分比', () {
    final mixed = ViewComposer.composeItem(
      item: item,
      allBatches: [bottles, millilitres, batch('瓶', 1, 5, 3)],
      now: today,
      warningDays: 3,
      lowRemainingPercent: 25,
    )!;
    expect(mixed.totalRemaining, isNull);
    expect(mixed.totalInitial, isNull);
    expect(mixed.percent, isNull);
    expect(mixed.lowRemaining, isTrue);
    expect(mixed.remainingWithPercents, '2 瓶（20%） · 500 ml（100%）');
  });

  testWidgets('窄屏大字分单位展示库存，快捷消耗明确首批单位', (tester) async {
    final actions = _Actions();
    await _pump(tester, actions, ConsumingRow(view: view));
    expect(find.textContaining('1 瓶'), findsWidgets);
    expect(find.textContaining('500 ml'), findsWidgets);
    expect(find.textContaining('501'), findsNothing);
    await tester.tap(find.text('−1 瓶'));
    expect(actions.calls.single.unit, '瓶');
    actions.replies.single.complete(const Success((logId: 'log', qty: 0.5)));
    await tester.pumpAndSettle();
    expect(find.text('已消耗 0.5 瓶'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('消耗弹层按单位预览和封顶，避免连点，失败保留表单后可重试', (tester) async {
    final actions = _Actions();
    await _pump(tester, actions, ConsumingRow(view: view));
    await tester.tap(find.text('记录消耗'));
    await tester.pumpAndSettle();
    bool selected(String label) => tester
        .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
        .selected;
    expect(selected('−1 瓶'), isTrue);
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.pump();
    expect(find.text('确认消耗 −1 瓶'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'ml'));
    await tester.pumpAndSettle();
    expect(find.text('剩余 500 ml'), findsOneWidget);
    expect(find.text('扣减后 0%'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '−15 ml'));
    await tester.pump();
    expect(selected('−15 ml'), isTrue);
    expect(find.text('扣减后 97%'), findsOneWidget);
    expect(find.text('扣减后剩余 485 ml'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '早餐');
    final confirm = find.text('确认消耗 −15 ml');
    await tester.tap(confirm);
    await tester.tap(confirm);
    expect(actions.calls, [(qty: 15.0, unit: 'ml', batch: null, note: '早餐')]);
    actions.replies.first.complete(const Failure('库存更新失败'));
    await tester.pumpAndSettle();
    expect(find.text('库存更新失败'), findsOneWidget);
    expect(find.text('早餐'), findsOneWidget);
    expect(selected('−15 ml'), isTrue);
    await tester.tap(confirm);
    actions.replies.last.complete(const Success((logId: 'log', qty: 8.0)));
    await tester.pumpAndSettle();
    expect(find.text('记录消耗 · 牛奶'), findsNothing);
    expect(find.text('已消耗 8 ml'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('耐用品批次保留校正和编辑，隐藏消耗操作', (tester) async {
    await _pump(
        tester,
        _Actions(),
        ListView(children: [
          BatchCard(batch: bottles, locationName: null, isConsumable: false),
        ]));
    expect(find.text('−1'), findsNothing);
    expect(find.text('✓完'), findsNothing);
    expect(find.text('校正'), findsOneWidget);
    expect(find.text('编辑批次'), findsOneWidget);
  });

  testWidgets('批次消耗只请求所点批次，耗尽的批次无快捷扣减入口', (tester) async {
    final actions = _Actions();
    final empty = batch('瓶', 0, 1, 3);
    await _pump(
        tester,
        actions,
        ListView(children: [
          for (final b in [bottles, millilitres, empty])
            BatchCard(batch: b, locationName: null, isConsumable: true),
        ]));
    expect(find.text('−1'), findsNWidgets(2));
    await tester.tap(find.text('−1').last);
    expect(actions.calls.single.batch, millilitres.id);
    expect(actions.calls.single.unit, 'ml');
    actions.replies.single.complete(const Success((logId: 'log', qty: 0.5)));
    await tester.pumpAndSettle();
    expect(find.text('已消耗 0.5 ml'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('物品库窄列正常显示两个单位，快捷扣减与标识一致', (tester) async {
    final actions = _Actions();
    await _pump(
        tester,
        actions,
        ListView(children: [
          IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                Expanded(child: ItemCard(view: view)),
                const Expanded(child: SizedBox.shrink()),
              ])),
        ]));
    expect(find.text('1 瓶（20%） · 500 ml（100%）'), findsOneWidget);
    await tester.tap(find.text('−1 瓶'));
    expect(actions.calls.single.unit, '瓶');
    actions.replies.single.complete(const Success((logId: 'log', qty: 1.0)));
    await tester.pumpAndSettle();
    expect(find.text('已消耗 1 瓶'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页记一笔按单位列余量并扣减', (tester) async {
    final actions = _Actions();
    await _pump(
        tester,
        actions,
        Builder(
            builder: (context) => TextButton(
                  onPressed: () => showQuickConsumeSheet(context),
                  child: const Text('打开'),
                )));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('1 瓶（20%） · 500 ml（100%）'), findsOneWidget);
    await tester.tap(find.text('−1 瓶'));
    expect(actions.calls.single.unit, '瓶');
    actions.replies.single.complete(const Success((logId: 'log', qty: 1.0)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情表头显示全部单位库存', (tester) async {
    await _pump(tester, _Actions(), ItemDetailPage(itemId: item.id));
    expect(find.text('在库 1 瓶 · 500 ml'), findsOneWidget);
  });
}
