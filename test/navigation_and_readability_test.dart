import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:warmpantry/core/theme/app_theme.dart';
import 'package:warmpantry/core/utils/expiry_helper.dart';
import 'package:warmpantry/features/home/home_page.dart';
import 'package:warmpantry/providers/inventory_providers.dart';
import 'package:warmpantry/providers/settings_provider.dart';
import 'package:warmpantry/widgets/common.dart';
import 'package:warmpantry/widgets/shell_scaffold.dart';
import 'package:warmpantry/widgets/tag.dart';

void main() {
  testWidgets('主导航通报当前标签，键盘可打开添加页并返回', (tester) async {
    final router = GoRouter(initialLocation: '/home', routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, __, shell) => ShellScaffold(shell: shell),
        branches: [
          for (final path in ['/home', '/library', '/consume', '/mine'])
            StatefulShellBranch(routes: [
              GoRoute(
                  path: path,
                  builder: (_, __) => Center(
                        child: TextButton(
                            onPressed: () {}, child: const Text('页面操作')),
                      )),
            ]),
        ],
      ),
      GoRoute(
        path: '/editor',
        builder: (_, __) => const SubPage(title: '录入', body: SizedBox()),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(routerConfig: router, theme: AppTheme.light()),
    ));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('首页')).flagsCollection.isSelected,
        Tristate.isTrue);
    await tester.tap(find.text('物品库'));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('物品库')).flagsCollection.isSelected,
        Tristate.isTrue);
    expect(tester.getSemantics(find.text('首页')).flagsCollection.isSelected,
        Tristate.isFalse);

    final add = find.bySemanticsLabel('添加物品');
    expect(tester.getSemantics(add).flagsCollection.isButton, isTrue);
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (tester.getSemantics(add).flagsCollection.isFocused ==
          Tristate.isTrue) {
        break;
      }
    }
    expect(tester.getSemantics(add).flagsCollection.isFocused, Tristate.isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('录入'), findsOneWidget);
    final back = find.byTooltip(
        MaterialLocalizations.of(tester.element(find.text('录入')))
            .backButtonTooltip);
    expect(back, findsOneWidget);
    final backTarget = tester.getRect(find.byType(AppBackButton));
    expect(backTarget.shortestSide,
        greaterThanOrEqualTo(kMinInteractiveDimension));
    await tester.tapAt(backTarget.topLeft + const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('物品库')).flagsCollection.isSelected,
        Tristate.isTrue);
  });

  testWidgets('首页动画结束后展示带千分位的真实库存', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsSeedProvider.overrideWithValue(const SettingsState()),
        expiringEntriesProvider.overrideWithValue([]),
        dashboardProvider.overrideWithValue((
          inStock: 1234,
          expiring: 0,
          todayConsume: 2,
          weekBars: [0, 0, 0, 0, 0, 0, 2],
          recentIntakes: [],
          streak: 1,
        )),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const HomePage()),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1,234'), findsOneWidget);
  });

  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    test('效期标签在 ${theme.brightness.name} 主题下的文字对比度达到 4.5:1', () {
      final colors = theme.extension<AppColors>()!;
      for (final status in ExpiryStatus.values) {
        final tag = Tag.fromStatus(status, '', theme.colorScheme, colors);
        final surface =
            Color.alphaBlend(tag.bg, theme.colorScheme.surfaceContainerLowest);
        final a = tag.fg.computeLuminance();
        final b = surface.computeLuminance();
        final contrast =
            a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
        expect(contrast, greaterThanOrEqualTo(4.5), reason: status.name);
      }
    });
  }
}
