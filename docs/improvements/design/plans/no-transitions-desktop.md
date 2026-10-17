# Fix: Windows 上调试时页面切换还是手机滑入动画

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/web-page-transitions
- **Needs new dependency**: none

## Why

仓库里有 `windows/` 目录（Windows 是当前唯一声明的桌面目标），桌面是"点击即达"，手机式的右侧滑入转场在桌面上显得廉价。Android / iOS 保持原生转场不动。

## Where

`lib/core/theme/app_theme.dart` 的 `_build`，当前没有 `pageTransitionsTheme`（`_build` 方法在 :159 附近）：

```dart
// lib/core/theme/app_theme.dart:159-163 — _build 开头（当前）
  static ThemeData _build(Brightness brightness, AppColors colors) {
    final scheme = brightness == Brightness.light ? _light : _dark;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
```

转场由 `lib/router/app_router.dart` 的 `_slidePage`（`CustomTransitionPage`）提供，但那只在 `pageBuilder` 命中的子页路由生效；主题层的 `pageTransitionsTheme` 是全局兜底，两者不冲突（`CustomTransitionPage` 自带 transitionsBuilder 时主题 builder 不介入）。本计划只加主题层兜底。

## The fix

按文章方案在主题里声明各平台 builder；桌面与 web 用零时长 builder，Android/iOS 用原生默认：

```dart
// target — app_theme.dart 顶部 import 区新增
import 'package:flutter/foundation.dart' show kIsWeb;

// target — AppTheme 类内（或文件顶层）新增
/// 桌面与 web 关闭手机转场（design-system animation：移动端保留原生转场）。
class _NoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

// target — _build 的 copyWith 参数里新增
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          TargetPlatform.android:
              kIsWeb ? const _NoPageTransitionsBuilder() : const ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS:
              kIsWeb ? const _NoPageTransitionsBuilder() : const CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: const _NoPageTransitionsBuilder(),
          TargetPlatform.macOS: const _NoPageTransitionsBuilder(),
          TargetPlatform.linux: const _NoPageTransitionsBuilder(),
          TargetPlatform.fuchsia: const _NoPageTransitionsBuilder(),
        },
      ),
```

## Steps

1. `lib/core/theme/app_theme.dart` 顶部加 `import 'package:flutter/foundation.dart' show kIsWeb;`（放在 `import 'package:flutter/material.dart';` 之后）。
2. 在 `AppTheme` 类后面新增 `_NoPageTransitionsBuilder` 类（文件顶层，`numericOf` 函数之前）。
3. 在 `_build` 的 `base.copyWith(...)` 里加 `pageTransitionsTheme:` 参数块。
4. `flutter analyze`。
5. 如本机可用：`flutter run -d windows` 打开任意子页确认转场即时切换；Android 模拟器确认滑入转场仍在。

## Check it

- `grep -c "_NoPageTransitionsBuilder" lib/core/theme/app_theme.dart` → ≥6（类名 1 次 + builders 里 5 次引用）
- `grep -c "pageTransitionsTheme" lib/core/theme/app_theme.dart` → 1
- `grep -c "kIsWeb" lib/core/theme/app_theme.dart` → 3（import 1 行 + android/ios 两个三元表达式）
- `flutter analyze` 无新增告警

## Don't touch

- `lib/router/app_router.dart` 的 `_slidePage`（子页自定义转场是 design-system animation 定义的移动端口径，保留）
- 转场时长/曲线参数

## STOP if

- `app_theme.dart` 已存在 `pageTransitionsTheme`（先到者已处理，报告差异）。
- Flutter SDK 对 `PageTransitionsBuilder` 的构造签名与上文不符（版本差异）。

## When you're done

在 Windows 上点任意子页：页面即时出现，没有滑入动画；Android 上仍有熟悉的滑入转场。
