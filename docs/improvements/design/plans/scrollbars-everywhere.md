# Fix: 列表滚动时看不到进度，也不知道还剩多少

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/scrollbars
- **Needs new dependency**: none

## Why

物品库一百多件时，用户滚到哪里、还有多少没有看，全凭感觉。App 声明的目标平台包含 Windows 桌面（移动端由本次的 `ScrollbarTheme` 全局兜底接管），一处 `scrollBehavior` 全局生效，手机上也多一条细进度提示。

## Where

`lib/app.dart` 的 `MaterialApp.router`，当前没有 `scrollBehavior`：

```dart
// lib/app.dart:41-46 — 当前（节选）
    return MaterialApp.router(
      title: '暖仓 WarmPantry',
      debugShowCheckedModeBanner: false,
      // 界面文案全中文，选择器/弹窗固定中文，不随系统语言切换
      locale: const Locale('zh', 'CN'),
```

全仓库无 `Scrollbar` / `scrollBehavior` 引用（已验证 `grep -rn "Scrollbar|scrollBehavior" lib` 仅命中主题无关行 0 处）。

## The fix

按文章的 automatic 方案：自定义 `MaterialScrollBehavior`，`buildScrollbar` 里包 `Scrollbar`，全局设置。用 `ScrollbarTheme` 把外观调成奶油暖盘色（thumb 用 `scheme.outline`，不抢视觉）。注意主 Tab 页（home/library/consume/mine）在 `ShellScaffold` 内因 `extendBody: true` 有底部悬浮 TabBar，滚动条会延伸到 TabBar 之下，可接受（thumb 本身半透明细条）；如想避开见"Don't touch"。

在 `lib/core/theme/app_theme.dart` 文件顶层（`numericOf` 之前）新增：

```dart
// target
/// 移动端也显示滚动条（design-system responsive：让用户知道滚到哪里）。
class AlwaysScrollbarBehavior extends MaterialScrollBehavior {
  const AlwaysScrollbarBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    return Scrollbar(controller: details.controller, child: child);
  }
}
```

在 `_build` 的 `base.copyWith(...)` 里新增（外观主题）：

```dart
// target
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStatePropertyAll(3),
        radius: Radius.circular(3),
        thumbColor: WidgetStatePropertyAll(scheme.outline),
      ),
```

在 `lib/app.dart` 的 `MaterialApp.router(...)` 参数里新增：

```dart
// target
      scrollBehavior: const AlwaysScrollbarBehavior(),
```

## Steps

1. `lib/core/theme/app_theme.dart`：新增 `AlwaysScrollbarBehavior` 类 + `scrollbarTheme` 参数（WidgetStatePropertyAll 需要 material import，文件已有）。
2. `lib/app.dart`：`MaterialApp.router` 里加 `scrollBehavior: const AlwaysScrollbarBehavior(),`。
3. `flutter analyze`。
4. 真机/模拟器打开物品库滚动：右缘出现 3px 圆角细条，松手后淡出。

## Check it

- `grep -c "AlwaysScrollbarBehavior" lib/app.dart lib/core/theme/app_theme.dart` → 两文件各 ≥1
- `grep -c "scrollbarTheme" lib/core/theme/app_theme.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- 横向滚动列表（chips、临期横滑）——`MaterialScrollBehavior` 的默认实现只在竖向主轴给 thumb，横向不受影响
- 任何单个页面（不要手动包 `Scrollbar`，会和全局行为叠加双重 thumb）
- 底部弹层内的 `SingleChildScrollView`（空间小，出现滚动条反而突兀；由默认行为决定，不特殊处理）

## STOP if

- 执行后发现某页面出现**双重**滚动条（说明该页已有人手动包了 `Scrollbar`）：停下报告该页面，不要局部拆除。

## When you're done

物品库滚一下：右缘有一条奶油色调细滚动条指示位置，桌面端同样生效。
