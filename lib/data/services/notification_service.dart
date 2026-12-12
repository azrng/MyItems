import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../core/constants/app_constants.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../database/app_database.dart';

class SummaryContent {
  final String title;
  final String body;
  const SummaryContent(this.title, this.body);
}

typedef ReminderStatus = ({bool notifications, bool exact});

/// Android 按当地时间接续提醒。Flutter 在库存或设置变更时更新摘要数据。
class NotificationService {
  static const _platform = MethodChannel('my_items/reminders');
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _legacyRemoved = false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init({
    required void Function(String payload) onNotificationTap,
  }) async {
    if (!_android || _ready) return;
    tzdata.initializeTimeZones();
    Future<void> handleTap() async {
      if (await _platform.invokeMethod<bool>('takeTap') == true) {
        onNotificationTap('/expiring');
      }
    }

    _platform.setMethodCallHandler((call) async {
      if (call.method == 'tap') await handleTap();
    });
    await handleTap();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('app_icon'),
      ),
      onDidReceiveNotificationResponse: (r) =>
          onNotificationTap(r.payload ?? ''),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload;
    if (launch?.didNotificationLaunchApp == true && payload != null) {
      onNotificationTap(payload);
    }
    _ready = true;
  }

  Future<ReminderStatus?> getStatus() async {
    if (!_android) return null;
    final status = await _platform.invokeMapMethod<String, bool>('status');
    if (status == null) return null;
    return (
      notifications: status['notifications'] == true,
      exact: status['exact'] == true
    );
  }

  /// 只在用户主动请求时申请系统通知权限。
  Future<bool> requestPermission() async {
    if (!_android) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return await android?.requestNotificationsPermission() ?? false;
  }

  Future<void> openNotificationSettings() =>
      _platform.invokeMethod<void>('notificationSettings');

  Future<void> openExactSettings() =>
      _platform.invokeMethod<void>('exactSettings');

  Future<void> rescheduleSummaries({
    required int hour,
    required int minute,
    required List<Item> items,
    required List<Batch> batches,
    required List<InventoryLog> recentLogs,
    required int warningDays,
  }) async {
    if (!_android) return;
    final plan = buildReminderPlan(
      hour: hour,
      minute: minute,
      items: items,
      batches: batches,
      recentLogs: recentLogs,
      warningDays: warningDays,
    );
    await _platform.invokeMethod<void>('replace', jsonEncode(plan));
    await _removeLegacyAlarms();
  }

  Future<void> cancelAll() async {
    if (!_android) return;
    await _platform.invokeMethod<void>('clear');
    await _removeLegacyAlarms();
  }

  Future<void> _removeLegacyAlarms() async {
    if (_legacyRemoved) return;
    try {
      for (final request in await _plugin.pendingNotificationRequests()) {
        if (request.id >= 100 && request.id < 107) {
          await _plugin.cancel(id: request.id);
        }
      }
      _legacyRemoved = true;
    } catch (error, stack) {
      developer.log('迁移旧版摘要闹钟失败', error: error, stackTrace: stack);
    }
  }

  /// 在暖启动时重新读取实际时区，更新摘要快照中的本地日历日期。
  Future<bool> handleClockShift({
    required Future<void> Function() reschedule,
    required Future<Map<String, String>> Function(
            Map<String, String> Function(Map<String, String>) transform)
        readWriteSettings,
  }) async {
    if (!_android || !_ready) return false;
    final String name;
    final int offset;
    try {
      name = await FlutterTimezone.getLocalTimezone();
      offset =
          tz.TZDateTime.now(tz.getLocation(name)).timeZoneOffset.inMilliseconds;
    } catch (_) {
      return false;
    }
    final current = await readWriteSettings((m) => m);
    final lastName = current[SettingKeys.lastTzName];
    final changed = lastName != null &&
        (lastName != name || current[SettingKeys.lastTzOffset] != '$offset');
    if (changed) await reschedule();
    await readWriteSettings((m) => {
          ...m,
          SettingKeys.lastTzName: name,
          SettingKeys.lastTzOffset: '$offset',
        });
    return changed;
  }
}

/// 内容只在跨过预警线、明天、当天、过期时改变。保存这些变化点，
/// Android 启动闹钟时用当地日期查找正文，长期不开 App 也无需预存逐日闹钟。
@visibleForTesting
Map<String, Object> buildReminderPlan({
  required int hour,
  required int minute,
  required List<Item> items,
  required List<Batch> batches,
  required List<InventoryLog> recentLogs,
  required int warningDays,
}) {
  final expiries = _reminderExpiries(items, batches);
  final changeDays = {
    -2147483648,
    for (final entry in expiries) ...[
      entry.day - warningDays,
      entry.day - 1,
      entry.day,
      entry.day + 1,
    ],
  }.toList()
    ..sort();
  final daily = <List<Object>>[];
  final clock = Fmt.clock(hour, minute);
  for (final day in changeDays) {
    final summary = _dailySummary(day, clock, warningDays, expiries);
    if (daily.isEmpty ||
        daily.last[1] != summary.title ||
        daily.last[2] != summary.body) {
      daily.add([day, summary.title, summary.body]);
    }
  }

  final saved = _savedExpiries(batches);
  return {
    'hour': hour,
    'minute': minute,
    'daily': daily,
    // 周报按投递时的当地时间划分统计周，因此只保存参与计算的绝对时间。
    'weekly': [
      for (final log in recentLogs)
        if (log.type == LogTypes.consume || log.type == LogTypes.archive)
          [
            log.createdAt.millisecondsSinceEpoch,
            log.type == LogTypes.consume,
            if (log.type == LogTypes.consume &&
                saved.containsKey(log.batchId)) ...[
              log.batchId,
              saved[log.batchId]!.millisecondsSinceEpoch
            ],
          ],
    ],
  };
}

@visibleForTesting
SummaryContent buildSummaryContent({
  required DateTime forDay,
  required List<Item> items,
  required List<Batch> batches,
  required List<InventoryLog> recentLogs,
  required int warningDays,
}) {
  if (forDay.weekday == DateTime.sunday &&
      forDay.hour == 21 &&
      forDay.minute == 0) {
    return _weeklySummary(forDay, batches, recentLogs);
  }
  return _dailySummary(
    _calendarDay(forDay),
    Fmt.clock(forDay.hour, forDay.minute),
    warningDays,
    _reminderExpiries(items, batches),
  );
}

int _calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

List<({int day, String name})> _reminderExpiries(
    List<Item> items, List<Batch> batches) {
  final names = {
    for (final item in items)
      if (!item.isArchived && item.reminderEnabled) item.id: item.name,
  };
  final earliest = <String, int>{};
  for (final batch in batches) {
    if (batch.remainingQuantity <= 0 || !names.containsKey(batch.itemId)) {
      continue;
    }
    final expiry = ExpiryHelper.effectiveExpiry(
      expiryDate: batch.expiryDate,
      openedAt: batch.openedAt,
      openShelfLifeDays: batch.openShelfLifeDays,
    );
    if (expiry == null) continue;
    final day = _calendarDay(expiry);
    final prior = earliest[batch.itemId];
    if (prior == null || day < prior) earliest[batch.itemId] = day;
  }
  return [
    for (final entry in earliest.entries)
      (day: entry.value, name: names[entry.key]!),
  ]..sort((a, b) => a.day.compareTo(b.day));
}

int _firstOnOrAfter(List<({int day, String name})> expiries, int day) {
  var low = 0;
  var high = expiries.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (expiries[middle].day < day) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

SummaryContent _dailySummary(
  int day,
  String clock,
  int warningDays,
  List<({int day, String name})> expiries,
) {
  final expired = _firstOnOrAfter(expiries, day);
  final tomorrow = _firstOnOrAfter(expiries, day + 1);
  final dueToday = tomorrow - expired;
  final dueTomorrow = _firstOnOrAfter(expiries, day + 2) - tomorrow;
  final included = _firstOnOrAfter(expiries, day + warningDays + 1);
  final names = <String>{};
  for (var i = 0; i < included && names.length < 3; i++) {
    names.add(expiries[i].name);
  }

  var title = '临期摘要';
  if (dueToday > 0) {
    title = '⚠️ $dueToday 件今天就到期';
  } else if (dueTomorrow > 0) {
    title = '⚠️ $dueTomorrow 件明天到期';
  }
  final detail = names.isEmpty ? '' : '：${names.join('、')}';
  return SummaryContent(
    title,
    '临期 ${included - expired} 件 · 已过期 $expired 件$detail'
    '（$clock 提醒可在我的-提醒设置调整）',
  );
}

SummaryContent _weeklySummary(
    DateTime sunday, List<Batch> batches, List<InventoryLog> logs) {
  final weekAgo = DateTime(
      sunday.year, sunday.month, sunday.day - 7, sunday.hour, sunday.minute);
  var consumed = 0;
  var archived = 0;
  final consumedBatches = <String>{};
  for (final log in logs) {
    if (!log.createdAt.isAfter(weekAgo) || log.createdAt.isAfter(sunday)) {
      continue;
    }
    if (log.type == LogTypes.consume) {
      consumed++;
      final batchId = log.batchId;
      if (batchId != null) consumedBatches.add(batchId);
    } else if (log.type == LogTypes.archive) {
      archived++;
    }
  }
  final saved = _savedExpiries(batches)
      .entries
      .where((expiry) =>
          consumedBatches.contains(expiry.key) &&
          !expiry.value.isBefore(sunday))
      .length;
  return SummaryContent(
      '📚 本周小结', '本周消耗 $consumed 件 · 归档 $archived 件 · 挽救 $saved 件临期');
}

Map<String, DateTime> _savedExpiries(List<Batch> batches) {
  final expiries = <String, DateTime>{};
  for (final batch in batches) {
    if (batch.remainingQuantity > 0) continue;
    final expiry = ExpiryHelper.effectiveExpiry(
      expiryDate: batch.expiryDate,
      openedAt: batch.openedAt,
      openShelfLifeDays: batch.openShelfLifeDays,
    );
    if (expiry != null) expiries[batch.id] = expiry;
  }
  return expiries;
}
