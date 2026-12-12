import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmpantry/core/constants/app_constants.dart';
import 'package:warmpantry/core/utils/formatters.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/services/notification_service.dart';
import 'package:warmpantry/providers/settings_provider.dart';

Item mkItem(
    {String id = 'i1',
    String name = '酸奶',
    bool archived = false,
    bool reminder = true}) {
  return Item(
    id: id,
    name: name,
    categoryId: 'c1',
    isConsumable: true,
    reminderEnabled: reminder,
    isArchived: archived,
    createdAt: DateTime(2026, 8, 1),
    updatedAt: DateTime(2026, 8, 1),
    archivedAt: null,
  );
}

Batch mkBatch({
  required String itemId,
  double remaining = 5,
  DateTime? expiryDate,
  DateTime? openedAt,
  int? shelfDays,
}) {
  return Batch(
    id: newId(),
    itemId: itemId,
    expiryDate: expiryDate,
    openedAt: openedAt,
    openShelfLifeDays: shelfDays,
    locationId: null,
    initialQuantity: 5,
    remainingQuantity: remaining,
    unit: '盒',
    notes: null,
    purchasePrice: null,
    purchaseDate: null,
    imagePath: null,
    batchLabel: 'B',
    createdAt: DateTime(2026, 8, 1),
  );
}

void main() {
  final now = DateTime(2026, 8, 26, 9);

  test('同一物品明天到期的两个批次只提醒一件，并显示实际提醒时刻', () {
    final items = [mkItem()];
    final batches = [
      mkBatch(itemId: 'i1', expiryDate: DateTime(2026, 8, 27)),
      mkBatch(itemId: 'i1', expiryDate: DateTime(2026, 8, 27)),
    ];
    final c = buildSummaryContent(
      forDay: now,
      items: items,
      batches: batches,
      recentLogs: const [],
      warningDays: 3,
    );
    expect(c.title, contains('1 件明天到期'));
    expect(c.body, contains('临期 1 件'));
    expect(c.body, contains('已过期 0 件'));
    expect('酸奶'.allMatches(c.body), hasLength(1));
    expect(c.body, contains('09:00'));
  });

  test('混合批次按各物品最早有效期统计，优先列出最紧急的三个不同名称', () {
    final c = buildSummaryContent(
      forDay: now,
      warningDays: 3,
      items: [
        mkItem(id: 'a', name: '燕麦'),
        mkItem(id: 'b', name: '牛奶'),
        mkItem(id: 'c', name: '鲜奶油'),
        mkItem(id: 'd', name: '青菜'),
        mkItem(id: 'e', name: '青菜'),
      ],
      batches: [
        mkBatch(itemId: 'a', expiryDate: DateTime(2026, 8, 29)),
        mkBatch(itemId: 'b', expiryDate: DateTime(2026, 8, 27)),
        mkBatch(itemId: 'c', expiryDate: DateTime(2026, 8, 28)),
        mkBatch(itemId: 'd', expiryDate: now),
        mkBatch(itemId: 'e', expiryDate: now),
        mkBatch(
            itemId: 'c',
            expiryDate: DateTime(2026, 9, 5),
            openedAt: DateTime(2026, 8, 23),
            shelfDays: 2),
        mkBatch(itemId: 'd', expiryDate: DateTime(2026, 8, 20), remaining: 0),
      ],
      recentLogs: const [],
    );
    expect(c.title, contains('2 件今天就到期'));
    expect(c.body, contains('临期 4 件 · 已过期 1 件'));
    expect(c.body, contains('鲜奶油、青菜、牛奶'));
    expect(c.body, isNot(contains('燕麦')));
  });

  test('物品级提醒开关关闭后不进入摘要（§4.9）', () {
    final items = [mkItem(reminder: false)];
    final batches = [mkBatch(itemId: 'i1', expiryDate: DateTime(2026, 8, 27))];
    final c = buildSummaryContent(
      forDay: now,
      items: items,
      batches: batches,
      recentLogs: const [],
      warningDays: 3,
    );
    expect(c.title, '临期摘要');
    expect(c.body, contains('临期 0 件'));
  });

  test('归档物品与余量为 0 的批次不进入摘要', () {
    final items = [mkItem(archived: true), mkItem(id: 'i2'), mkItem(id: 'i3')];
    final batches = [
      mkBatch(itemId: 'i1', expiryDate: now),
      mkBatch(itemId: 'i2', expiryDate: now, remaining: 0),
      mkBatch(itemId: 'i3'),
    ];
    final c = buildSummaryContent(
      forDay: now,
      items: items,
      batches: batches,
      recentLogs: const [],
      warningDays: 3,
    );
    expect(c.body, contains('临期 0 件'));
  });

  test('周日自动切换周报口径（§4.9）', () {
    // 2026-08-30 是周日
    final sunday = DateTime(2026, 8, 30, 21);
    final items = [mkItem()];
    final batches = [
      mkBatch(itemId: 'i1', expiryDate: DateTime(2026, 8, 31)),
      mkBatch(itemId: 'i1', expiryDate: DateTime(2026, 9, 1), remaining: 3),
    ];
    final logs = [
      InventoryLog(
        id: 'l1',
        itemId: 'i1',
        batchId: null,
        type: LogTypes.consume,
        quantity: 2,
        unit: '盒',
        locationText: null,
        source: LogSources.manual,
        note: null,
        createdAt: sunday.subtract(const Duration(days: 1)),
      ),
    ];
    final c = buildSummaryContent(
      forDay: sunday,
      items: items,
      batches: batches,
      recentLogs: logs,
      warningDays: 3,
    );
    expect(c.title, contains('本周小结'));
    expect(c.body, contains('本周消耗 1 件'));
    expect(c.body, contains('归档 0 件'));
  });

  test('周日早上仍汇总当天到期的物品', () {
    final sunday = DateTime(2026, 8, 30, 8, 30);
    final c = buildSummaryContent(
      forDay: sunday,
      items: [mkItem()],
      batches: [mkBatch(itemId: 'i1', expiryDate: sunday)],
      recentLogs: const [],
      warningDays: 3,
    );
    expect(c.title, contains('1 件今天就到期'));
  });

  test('摘要数据包含数月后到期的提醒，且内容随日历变化', () {
    final expiry = DateTime(2027, 1, 10);
    final plan = buildReminderPlan(
      hour: 8,
      minute: 30,
      items: [mkItem()],
      batches: [mkBatch(itemId: 'i1', expiryDate: expiry)],
      recentLogs: const [],
      warningDays: 3,
    );
    final daily = plan['daily']! as List<List<Object>>;
    final day = DateTime.utc(2027, 1, 10).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    expect(daily.lastWhere((entry) => (entry.first as int) <= day - 4)[2],
        contains('临期 0 件'));
    expect(daily.lastWhere((entry) => (entry.first as int) <= day - 3)[2],
        contains('临期 1 件'));
    expect(daily.lastWhere((entry) => (entry.first as int) <= day - 1)[1],
        contains('1 件明天到期'));
    expect(daily.lastWhere((entry) => (entry.first as int) <= day)[1],
        contains('1 件今天就到期'));
    expect(daily.last[2], contains('已过期 1 件'));
    expect(plan['weekly'], isEmpty);
  });

  test('周报数据保留流水绝对时间与已用完批次的效期', () {
    final logTime = DateTime.parse('2026-08-30T21:15:00+09:00');
    final expiry = DateTime.parse('2026-09-03T00:00:00+09:00');
    final batch = mkBatch(itemId: 'i1', remaining: 0, expiryDate: expiry);
    final plan = buildReminderPlan(
      hour: 8,
      minute: 30,
      items: [mkItem()],
      batches: [batch],
      recentLogs: [
        InventoryLog(
          id: 'tokyo-log',
          itemId: 'i1',
          batchId: batch.id,
          type: LogTypes.consume,
          quantity: 1,
          unit: '盒',
          locationText: null,
          source: LogSources.manual,
          note: null,
          createdAt: logTime,
        ),
      ],
      warningDays: 3,
    );
    expect(plan['weekly'], [
      [
        logTime.millisecondsSinceEpoch,
        true,
        batch.id,
        expiry.millisecondsSinceEpoch
      ],
    ]);
  });

  test('settingsFromMap：KV → 类型化设置', () {
    final s = settingsFromMap({
      SettingKeys.themeMode: 'dark',
      SettingKeys.nickname: '阿仓',
      SettingKeys.expiryWarningDays: '5',
      SettingKeys.lowRemainingPercent: '30',
      SettingKeys.onboardingDone: '1',
      SettingKeys.summaryHour: '20',
      SettingKeys.summaryMinute: '15',
      SettingKeys.bellReadDate: '2026-8-28',
      SettingKeys.lastBackupOk: '0',
      SettingKeys.lastBackupError: '磁盘已满',
    });
    expect(s.themeMode, ThemeMode.dark);
    expect(s.nickname, '阿仓');
    expect(s.expiryWarningDays, 5);
    expect(s.lowRemainingPercent, 30);
    expect(s.onboardingDone, isTrue);
    expect(s.summaryHour, 20);
    expect(s.summaryMinute, 15);
    expect(s.bellReadDate, DateTime(2026, 8, 28));
    expect(s.lastBackupOk, isFalse);
    expect(s.lastBackupError, '磁盘已满');
  });

  test('settingsFromMap：空表给默认值', () {
    final s = settingsFromMap(const {});
    expect(s.themeMode, ThemeMode.system);
    expect(s.nickname, SettingDefaults.nickname);
    expect(s.expiryWarningDays, SettingDefaults.expiryWarningDays);
    expect(s.lowRemainingPercent, SettingDefaults.lowRemainingPercent);
    expect(s.onboardingDone, isFalse);
  });
}
