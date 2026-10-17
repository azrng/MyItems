# Fix: 长按选择文字时的选中色和光标是系统默认蓝

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/selection-color
- **Needs new dependency**: none

## Why

应用里有 21 处输入框（物品名、规格、数量、备注、坚果云配置等），长按文字时的选区高亮和拖拽把手还是 Material 默认的蓝紫色，和奶油暖盘的陶土橙视觉完全无关。把选中色换成品牌色后，编辑体验才像"这个 App 自己的"。

## Where

`lib/core/theme/app_theme.dart` 的 `_build`，当前没有 `textSelectionTheme`（`_build` 方法在 :159 附近）：

```dart
// lib/core/theme/app_theme.dart:159-163 — _build 开头（当前）
  static ThemeData _build(Brightness brightness, AppColors colors) {
    final scheme = brightness == Brightness.light ? _light : _dark;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
```

输入框确实存在（示例证据）：`lib/features/editor/editor_page.dart:439` 有 `TextFormField(`，全应用 21 处。

## The fix

按文章的方案，在 `_build` 的 `base.copyWith(...)` 里加 `textSelectionTheme`。品牌色用陶土橙 `scheme.primary`（浅色 `#DE7931` / 深色 `#E08A45`）：选区加透明度铺在文字后面，光标和把手用全色（小元素，不挡文字）：

```dart
// target — 在 copyWith 的参数列表里新增（放在 textTheme 之后即可）
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: scheme.primary.withValues(alpha: 0.3),
        cursorColor: scheme.primary,
        selectionHandleColor: scheme.primary,
      ),
```

注意：本仓库 Flutter 版本使用 `withValues(alpha:)`（现有代码如 `lib/widgets/shell_scaffold.dart:79` 的写法），不要用已废弃的 `withOpacity`。

## Steps

1. 打开 `lib/core/theme/app_theme.dart`，定位 `_build` 方法里的 `return base.copyWith(`。
2. 在 `scaffoldBackgroundColor: scheme.surface,` 的下一行插入「The fix」里的 5 行代码。
3. 运行 `flutter analyze`。

## Check it

- `grep -c "textSelectionTheme" lib/core/theme/app_theme.dart` → 1
- `grep -c "selectionHandleColor" lib/core/theme/app_theme.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- 任何输入框 widget（`TextField`/`TextFormField`）本身——主题全局生效，不需要逐个改
- `cursorErrorColor`、`errorColor` 等其他主题字段

## STOP if

- `_build` 方法结构与引用不符（已被重构）。
- `flutter analyze` 报 `withValues` 不存在（说明 Flutter 版本过旧，停下报告，不要改回 `withOpacity`）。

## When you're done

打开「添加物品」页，长按物品名里的文字：选区高亮和两个拖拽把手都是陶土橙。
