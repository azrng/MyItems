import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'core/constants/changelog.dart';
import 'core/theme/app_theme.dart';
import 'providers/actions.dart';
import 'providers/core_providers.dart';
import 'providers/settings_provider.dart';
import 'router/app_router.dart';

/// WarmPantry 应用根：MaterialApp.router + 浅色/深色奶油暖盘主题。
class WarmPantryApp extends ConsumerStatefulWidget {
  const WarmPantryApp({super.key});

  @override
  ConsumerState<WarmPantryApp> createState() => _WarmPantryAppState();
}

class _WarmPantryAppState extends ConsumerState<WarmPantryApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    // 首帧后初始化平台服务与启动钩子，避免阻塞启动
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  /// 回前台：时区/时钟可能已变化，重挂摘要提醒（timezone-change 惯例）。
  Future<void> _onResume() async {
    await ref.read(inventoryActionsProvider).handleClockShiftIfNeeded();
  }

  Future<void> _bootstrap() async {
    final router = ref.read(appRouterProvider);
    await ref.read(notificationServiceProvider).init(
      onNotificationTap: (String payload) {
        if (mounted &&
            payload.isNotEmpty &&
            router.routeInformationProvider.value.uri.path != payload) {
          router.push(payload);
        }
      },
    );
    if (!mounted) return;
    final actions = ref.read(inventoryActionsProvider);
    await actions.handleClockShiftIfNeeded();
    await actions.onAppStart();
    await _maybeShowChangelog();
  }

  /// 升级后首次打开：弹「这次更新了什么」（首装与同版本不弹）。
  Future<void> _maybeShowChangelog() async {
    try {
      final settings = ref.read(settingsProvider.notifier);
      final seen = await settings.getSeenChangelogVersion();
      final info = await PackageInfo.fromPlatform();
      await settings.markChangelogSeen(info.version);
      if (seen == null || seen == info.version) return; // 首装或已是最新
      final changes =
          Changelog.unseenChanges(lastSeen: seen, current: info.version);
      if (changes.isEmpty || !mounted) return;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Theme.of(ctx).colorScheme.surfaceContainerLowest,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('这次更新了什么 ✨',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          content: Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in changes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text('· $line',
                          style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.6,
                              fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (_) {
      // 版本读取失败不影响启动
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    return MaterialApp.router(
      title: '暖仓 WarmPantry',
      debugShowCheckedModeBanner: false,
      // 界面文案全中文，选择器/弹窗固定中文，不随系统语言切换
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      // 移动端也显示滚动条（scrollbars 惯例，桌面端框架已自带）
      scrollBehavior: const AlwaysScrollbarBehavior(),
      routerConfig: router,
      // 正文跟随系统字号，在已适配的 1.3 倍范围内保留平台缩放曲线。
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: mediaQuery.textScaler.clamp(maxScaleFactor: 1.3),
          ),
          child: child!,
        );
      },
    );
  }
}
