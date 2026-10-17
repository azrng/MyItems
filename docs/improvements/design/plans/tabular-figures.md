# Fix: 统计数字和小数数量在跳动排列时对不齐

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/tabular-figures
- **Needs new dependency**: none

## Why

首页三张统计卡、消耗记录的 ±数量、批次卡的「2.5 / 5 袋」这些数字会因记录增减而变化：非等宽数字下 `1`→`4` 时整行轻微抖动；列表里上下两行的数量也钉不齐。等宽数字（tabular figures）一行字体参数解决，且只加在"数字本身"，不污染正文。

## Where

数字展示集中走 `StatCard.value` 与衬线数字工具，当前全仓库无 `FontFeature`（`grep -rn "FontFeature" lib` 0 命中）：

```dart
// lib/widgets/common.dart:219-226 — StatCard 数值（当前）
              Text(value,
                  maxLines: isText ? 1 : null,
                  overflow: isText ? TextOverflow.ellipsis : null,
                  style: TextStyle(
                      fontSize: isText ? 14 : 26,
                      fontWeight: FontWeight.w700,
                      color: alert ? scheme.onPrimaryContainer : scheme.onSurface)),

// lib/core/theme/app_theme.dart:234-243 — numericOf 只处理 fontFamily（当前）
TextTheme numericOf(TextTheme base) {
  const family = ['Fraunces', 'serif'];
  TextStyle f(TextStyle? s) => (s ?? const TextStyle()).copyWith(fontFamilyFallback: family);
  return base.copyWith(
    displayLarge: f(base.displayLarge), displayMedium: f(base.displayMedium),
    displaySmall: f(base.displaySmall), headlineLarge: f(base.headlineLarge),
    headlineMedium: f(base.headlineMedium), headlineSmall: f(base.headlineSmall),
    titleLarge: f(base.titleLarge),
  );
}
```

## The fix

在**衬线数字工具层**一次性解决：`numericOf` 的 `f()` 给所有衬线数字样式加 `FontFeature.tabularFigures()`（design-system：衬线数字专用于统计/天数/金额，正是"会变/会对齐"的数字群），再给 `StatCard.value` 显式补上（它用 `fontSize: 26` 直排、`numericOf` 只覆盖 title 以上的 textTheme 档，`Theme.of(context).textTheme` 中小档数字不一定经过它）。正文句子里的数字不加（文章规则：句中数字保持默认）。

```dart
// target — app_theme.dart numericOf
TextTheme numericOf(TextTheme base) {
  const family = ['Fraunces', 'serif'];
  TextStyle f(TextStyle? s) => (s ?? const TextStyle()).copyWith(
        fontFamilyFallback: family,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
  return base.copyWith(
    displayLarge: f(base.displayLarge), displayMedium: f(base.displayMedium),
    displaySmall: f(base.displaySmall), headlineLarge: f(base.headlineLarge),
    headlineMedium: f(base.headlineMedium), headlineSmall: f(base.headlineSmall),
    titleLarge: f(base.titleLarge),
  );
}
```

```dart
// target — common.dart StatCard 数值
              Text(value,
                  maxLines: isText ? 1 : null,
                  overflow: isText ? TextOverflow.ellipsis : null,
                  style: TextStyle(
                      fontSize: isText ? 14 : 26,
                      fontWeight: FontWeight.w700,
                      fontFeatures: isText
                          ? null
                          : const [FontFeature.tabularFigures()],
                      color: alert ? scheme.onPrimaryContainer : scheme.onSurface)),
```

`FontFeature` 来自 `dart:ui`，`flutter/material.dart` 已重导出，无需新 import。

## Steps

1. `lib/core/theme/app_theme.dart`：`numericOf.f()` 加 `fontFeatures`（照上）。
2. `lib/widgets/common.dart`：`StatCard` 数值 Text 加 `fontFeatures`（`isText` 时为 null，物品名等文本值不受影响）。
3. `flutter analyze`。
4. 验证：首页三张统计卡数字底部对齐；消耗中心记一笔后看今日计数无左右抖动（多记几笔对比）。

## Check it

- `grep -c "tabularFigures" lib/core/theme/app_theme.dart lib/widgets/common.dart` → 两文件各 1
- `flutter analyze` 无新增告警

## Don't touch

- 正文句子里的数字（如「本周共 23 次」span）——按文章规则保持比例数字
- `Meter` 百分比、`Fmt.quantity` 等数据层（数字格式化归 fix-number-formatting.md 的口径，此处只管字形宽度）

## STOP if

- `numericOf` 结构与引用不符。
- Fraunces 回退字体（系统 serif）不支持 tabular 特性导致渲染异常（理论上 FontFeature 是声明式的，不支持时静默忽略）——若目测发现数字间距异常，停下报告。

## When you're done

首页统计卡三个数字底边整齐如表格；消耗计数变化时不再左右微跳。
