# Fix: 周柱状图数据变化时瞬间跳变，系统开"减弱动态"也不停

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: 本项为补充评审（无目录文章），方法论来自技能 `flutter-motion`（references/motion.md：Timing and easing / Performance and reduced motion）；动效参数来自 `design-system.yaml` 2.1.0 `animation.progress_meter`（350–500ms cubic-bezier(0.22,0.9,0.3,1)）与 `animation.reduced_motion`
- **Needs new dependency**: none

**前置条件：建议先执行 `fab-meter-bars-flat-colors.md`**（本计划在其产物上叠加动画；若先执行本计划，柱体仍是渐变也能工作，但会重复触碰同一代码块）。

## Why

首页周柱状图的高度是随消耗记录即时计算的，今天记一笔，"日"柱瞬间从 3 跳到 4，变化发生了但没被"看见"。给柱高一条 400ms easeOutCubic 过渡，涨落可感知；同时全 App 目前没有任何地方响应系统"减弱动态效果"（design-system 明确要求），这里建立全 App 通用的判断入口。

## Where

```dart
// lib/features/home/home_widgets.dart:95-118 — WeekBars build（当前，柱体部分）
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++) ...[
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        height: 76 * (values[i] / maxV),
                        width: 22,
```

全仓库无 `disableAnimations` 引用（已验证 `grep -rn "disableAnimations" lib` 为 0 命中）。

## The fix

**第一部分：全 App 减弱动态判断入口。** 在 `lib/widgets/common.dart` 顶部（import 之后、`SectionHeader` 之前）新增一个全局函数，后续所有动效接入都走它（本计划只接 WeekBars 一处作为样板）：

```dart
// target — lib/widgets/common.dart 新增
/// 系统「减弱动态效果」开启时返回 true（design-system animation.reduced_motion）。
/// 所有自定义动效在 true 时必须直接呈现终值。
bool disableAnimationsOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);
```

**第二部分：WeekBars 柱高动画。** 柱高是布局属性，最省的机制是 `ImplicitlyAnimatedWidget` 家族的 `AnimatedContainer`（flutter-motion：implicit animation 优先）。柱高 400ms、`Curves.easeOutCubic`（对应 design-system progress_meter 350–500ms 档）；减弱动态时用 `duration: Duration.zero` 直接呈现终值：

```dart
// target — 柱体 Container 换成 AnimatedContainer
                      AnimatedContainer(
                        duration: disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 400),
                        curve: Curves.easeOutCubic,
                        height: 76 * (values[i] / maxV),
                        width: 22,
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(7)),
                          color: values[i] == 0
                              ? scheme.surfaceContainerHighest
                              : scheme.primary,
                        ),
                      ),
```

注意：`AnimatedContainer` 在无前序动画的首次构建也会从 0 播放吗？不会——首次 build 时 tween 从当前值（即终值）出发，视觉上等于直接出现；只有 `values` 变化引起的重建才产生过渡。这正是我们要的"只动变化"。

## Steps

1. `lib/widgets/common.dart`：新增 `disableAnimationsOf` 全局函数（含中文注释，照"The fix"）。
2. `lib/features/home/home_widgets.dart`：`WeekBars` 柱体 `Container` → `AnimatedContainer`（duration/curve 照抄；`decoration` 若已按 fix-fab-meter-bars-flat-colors.md 改为纯色则保持纯色写法）。
3. **`home_widgets.dart` 当前没有 import `common.dart`**，需新增 `import '../../widgets/common.dart';`（与既有相对 import 放在一起）。
4. `flutter analyze`。
5. 验证：`flutter run`，今天记一笔消耗，观察"日"柱平滑长高；再在开发者选项开启"移除动画/减弱动态"后重复，柱高直接跳到终值。

## Check it

- `grep -c "disableAnimationsOf" lib/widgets/common.dart lib/features/home/home_widgets.dart` → 两文件各 ≥1
- `grep -c "AnimatedContainer" lib/features/home/home_widgets.dart` → 1
- `grep -c "import '../../widgets/common.dart'" lib/features/home/home_widgets.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- `Meter`（`TweenAnimationBuilder` 已有 400ms 过渡，其 reduced-motion 接入是独立一行改动，但为控制单计划改动面，合并进本计划的反面——留给后续复用 `disableAnimationsOf` 时顺手做；本计划不碰 `meter.dart`）
- TabBar 圆点 `AnimatedContainer`（`lib/widgets/shell_scaffold.dart:138`，200ms 已足够克制，保持现状）
- 弹簧弹层（归 fix-spring-bottom-sheets.md）

## STOP if

- `WeekBars` 柱体已不是「Where」引用的结构（先执行了其他计划且结构变化）——按新结构等价替换 `Container`→`AnimatedContainer` 仍可继续，但 decoration 部分不要回退纯色改动。
- `MediaQuery.disableAnimationsOf` 在当前 SDK 不存在（版本差异）。

## When you're done

今天记一笔消耗回首页："日"柱平滑长高 400ms；系统开减弱动态后同一操作直接到位。
