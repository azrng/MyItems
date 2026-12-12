import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmpantry/data/database/app_database.dart';
import 'package:warmpantry/data/repositories/inventory_repository.dart';
import 'package:warmpantry/data/services/notification_service.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/core_providers.dart';
import 'package:warmpantry/providers/settings_provider.dart';

class _Reminders extends Fake implements NotificationService {
  final delivered = <String>[];
  Completer<void>? entered;
  Completer<void>? pause;

  @override
  Future<void> rescheduleSummaries({
    required int hour,
    required int minute,
    required List<Item> items,
    required List<Batch> batches,
    required List<InventoryLog> recentLogs,
    required int warningDays,
  }) async {
    final message = buildSummaryContent(
      forDay: DateTime(2026, 8, 26, hour, minute),
      items: items,
      batches: batches,
      recentLogs: recentLogs,
      warningDays: warningDays,
    );
    entered?.complete();
    await pause?.future;
    delivered.add(message.body);
  }

  @override
  Future<void> cancelAll() async => delivered.clear();
}

void main() {
  test('冷启动读到已提交库存，关闭提醒会等待先前挂钟结束', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = DriftInventoryRepository(db);
    final reminders = _Reminders();
    final container = ProviderContainer(overrides: [
      inventoryRepositoryProvider.overrideWithValue(repo),
      notificationServiceProvider.overrideWithValue(reminders),
      settingsSeedProvider.overrideWithValue(const SettingsState(
          dailySummaryEnabled: true, autoBackupEnabled: false)),
    ]);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final day = DateTime(2026, 8, 26);
    await repo.insertItem(ItemsCompanion.insert(
        id: 'milk',
        name: '低温牛奶',
        categoryId: 'food',
        createdAt: day,
        updatedAt: day));
    await repo.insertBatch(BatchesCompanion.insert(
        id: 'batch',
        itemId: 'milk',
        batchLabel: '第一批',
        createdAt: day,
        expiryDate: Value(day)));

    final actions = container.read(inventoryActionsProvider);
    await actions.onAppStart();
    expect(reminders.delivered.single, contains('低温牛奶'));
    reminders.pause = Completer<void>();
    reminders.entered = Completer<void>();
    final pending = actions.rescheduleReminderSummaries();
    await reminders.entered!.future;
    await container.read(settingsProvider.notifier).setSummary(enabled: false);
    final cancel = actions.rescheduleReminderSummaries();
    reminders.pause!.complete();
    await Future.wait([pending, cancel]);
    expect(reminders.delivered, isEmpty);
  });
}
