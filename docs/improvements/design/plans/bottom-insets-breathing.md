# Fix: 列表最后一项贴着系统手势条，滚到底也被压住

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/safe-area-replacement
- **Needs new dependency**: none

## Why

四个主 Tab 页都是 `extendBody: true` + 固定 `padding bottom: 120` 的滚动列表：手势条小的设备上最后一件物品和悬浮 TabBar 之间有富余，手势条大的设备（如 iPhone Pro Max / 全面屏 Android）上 120px 不够，最后一项被压在 TabBar 下面。把死值换成"系统手势条高度 + 内容呼吸空间"的动态值。

## Where

四处主 Tab 列表的固定底距：

```dart
// lib/features/home/home_page.dart:29-32 — 当前
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppTheme.pagePadding, 12, AppTheme.pagePadding, 120),
```

```dart
// lib/features/consume/consume_page.dart:41-44 — 当前
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppTheme.pagePadding, 12, AppTheme.pagePadding, 120),
```

```dart
// lib/features/mine/mine_page.dart:35-38 — 当前
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppTheme.pagePadding, 12, AppTheme.pagePadding, 120),
```

```dart
// lib/features/library/library_page.dart:144-147 — 当前（多选态 307 行同值）
                          padding: const EdgeInsets.fromLTRB(
                              AppTheme.pagePadding,
                              4,
                              AppTheme.pagePadding,
                              120),
```

```dart
// lib/features/library/library_page.dart:306-309 — _MultiSelectBody 网格（当前）
      padding: const EdgeInsets.fromLTRB(
          AppTheme.pagePadding, 4, AppTheme.pagePadding, 120),
```

悬浮 TabBar 自身高 68 + 底边距 14 + 顶部 FAB 上探 28（`lib/widgets/shell_scaffold.dart:52-53,88`）≈ 110px 视觉占位，当前 120px 即"TabBar 高度 + 10px 呼吸"，不含手势条。

## The fix

主 Tab 页的列表底距改为「悬浮栏占位 104 + 手势条动态高度」的内联动态值（悬浮 TabBar 自身高 68 + 上下 margin 8 + FAB 上探 28 ≈ 104px 视觉占位；键盘弹出时 `padding.bottom` 归零而手势条高度恒在 `viewPadding.bottom`——列表底距必须跟手势条，所以用 `viewPaddingOf`）。不需要独立的 `BottomPadding` 组件：本仓库只有 4 个文件 5 处调用点，内联一行表达式比多一个共享文件更直白（KISS）。

四处主 Tab 页的列表底距统一改为：

```dart
// target — 四处主 Tab 页（home/consume/mine/library 两处）
          padding: EdgeInsets.fromLTRB(
              AppTheme.pagePadding,
              12,
              AppTheme.pagePadding,
              104 + MediaQuery.viewPaddingOf(context).bottom),
```

（library 两处第二参数是 `4` 不是 `12`，其余同。）

子页（`SubPage` 包裹的 archive/backup/categories/expiring/locations/about）非 `extendBody`，`Scaffold.body` 不延伸到导航栏下，现有布局已安全——**不在本计划范围**。

## Steps

1. `lib/features/home/home_page.dart:29-32`、`lib/features/consume/consume_page.dart:41-44`、`lib/features/mine/mine_page.dart:35-38`：`const EdgeInsets.fromLTRB(...)` → 非 const `EdgeInsets.fromLTRB(..., 104 + MediaQuery.viewPaddingOf(context).bottom)`。
2. `lib/features/library/library_page.dart` 两处（144、306）同样替换（顶距保持 4）。
3. `flutter analyze`。
4. 验证：全面屏模拟器滚到物品库最底部，最后一件卡片完整可见且与 TabBar 有间隙；实体键设备（无手势条）底部留 104px 不变。

## Check it

- `grep -c "104 + MediaQuery.viewPaddingOf(context).bottom" lib/features/home/home_page.dart lib/features/consume/consume_page.dart lib/features/mine/mine_page.dart lib/features/library/library_page.dart` → 1+1+1+2 = 5
- `grep -c ", 120)" lib/features/home/home_page.dart lib/features/consume/consume_page.dart lib/features/mine/mine_page.dart lib/features/library/library_page.dart` → 0
- `flutter analyze` 无新增告警

## Don't touch

- `ShellScaffold` 的 `SafeArea(top: false)`（TabBar 自身的包裹，职责不同）
- 底部弹层（`AppBottomSheet` 已用 `viewInsetsOf` + `paddingOf` 做避让，正确，不动）
- 子页 `SubPage` 与各子页列表

## STOP if

- 某处当前 padding 与引用不符（如有人已改成别的值）。
- 修改后键盘弹出时列表底部出现异常大空白（说明误用了 `viewInsetsOf`，检查是否照抄了正确字段）。

## When you're done

全面屏设备滚到物品库最底：最后一张卡片完整露出，距悬浮 TabBar 有呼吸空间；手势条再高也不压内容。
