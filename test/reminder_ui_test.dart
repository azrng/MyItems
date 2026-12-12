import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:warmpantry/app.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/data/models/view_models.dart';
import 'package:warmpantry/data/services/notification_service.dart';
import 'package:warmpantry/features/expiring/expiring_page.dart';
import 'package:warmpantry/features/mine/mine_page.dart';
import 'package:warmpantry/features/onboarding/onboarding_page.dart';
import 'package:warmpantry/providers/actions.dart';
import 'package:warmpantry/providers/core_providers.dart';
import 'package:warmpantry/providers/inventory_providers.dart';
import 'package:warmpantry/providers/settings_provider.dart';
import 'package:warmpantry/router/app_router.dart';

import 'inventory_interaction_regression_test.dart' as fixtures;

class AuditRepository extends fixtures.MemoryRepo {
  @override
  Future<void> setSettings(Map<String, String> values) async =>
      settings.addAll(values);
}

class AuditActions extends Fake implements InventoryActions {
  int starts = 0;
  int resumes = 0;
  int schedules = 0;

  @override
  Future<void> onAppStart() async => starts++;

  @override
  Future<void> handleClockShiftIfNeeded() async => resumes++;

  @override
  Future<bool> rescheduleReminderSummaries() async {
    schedules++;
    return true;
  }

  @override
  Future<bool> runAutoBackupNow() async => true;
}

class AuditNotifications extends Fake implements NotificationService {
  int permissionRequests = 0;

  @override
  Future<void> init(
      {required void Function(String payload) onNotificationTap}) async {}

  @override
  Future<ReminderStatus?> getStatus() async =>
      (notifications: false, exact: false);

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return false;
  }
}

void main() {
  testWidgets('保存已开启的提醒会检查系统权限，拒绝后显示实际状态', (tester) async {
    for (final startsOn in [true, false]) {
      final notifications = AuditNotifications();
      final actions = AuditActions();
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(startsOn),
        overrides: [
          inventoryRepositoryProvider.overrideWithValue(AuditRepository()),
          settingsSeedProvider
              .overrideWithValue(SettingsState(dailySummaryEnabled: startsOn)),
          notificationServiceProvider.overrideWithValue(notifications),
          inventoryActionsProvider.overrideWithValue(actions),
        ],
        child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => showReminderSheet(context),
                        child: const Text('打开展示'))))),
      ));
      await tester.tap(find.text('打开展示'));
      await tester.pumpAndSettle();
      if (!startsOn) {
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('保存'));
      await tester.pump(const Duration(milliseconds: 450));
      expect(notifications.permissionRequests, 1);
      expect(actions.schedules, 1);
      expect(find.text('设置已保存，系统通知未开启'), findsOneWidget);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('返回前台会重新检查时区', (tester) async {
    final spy = AuditActions();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('首页'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(overrides: [
      appRouterProvider.overrideWithValue(router),
      inventoryActionsProvider.overrideWithValue(spy),
      notificationServiceProvider.overrideWithValue(AuditNotifications()),
      inventoryRepositoryProvider.overrideWithValue(AuditRepository()),
      settingsSeedProvider.overrideWithValue(const SettingsState()),
    ], child: const WarmPantryApp()));
    await tester.pumpAndSettle();
    expect(spy.starts, 1);
    final previousResumes = spy.resumes;
    for (final state in [
      AppLifecycleState.resumed,
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    expect(spy.resumes, greaterThan(previousResumes));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('优先计数遵循预警阈值，筛选触控范围至少 48dp', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final event =
        ExpiringEntry(view: fixtures.view, days: 6, openOverdue: false);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          expiringEntriesProvider.overrideWithValue([event]),
          settingsSeedProvider.overrideWithValue(const SettingsState()),
        ],
        child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.3)),
                child: child!),
            home: const ExpiringPage())));
    await tester.pumpAndSettle();
    expect(find.text('没有需要优先处理的临期件'), findsOneWidget);
    final chip = find.widgetWithText(InkWell, '3 天内');
    expect(tester.getSize(chip.first).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('3 天内'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('该分组暂无物品'), findsOneWidget);
    expect(find.text('没有需要优先处理的临期件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('短屏大字号可滚动访问开始使用按钮', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.3)),
                child: child!),
            home: const OnboardingPage())));
    await tester.ensureVisible(find.text('开始使用'));
    await tester.pumpAndSettle();
    expect(find.text('开始使用').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
