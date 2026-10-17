# Fix: FAB、进度条和周柱状图还是旧版渐变，颜色也偏浅

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: 本项为补充评审（无目录文章），事实源为仓库 `design-system.yaml` 2.1.0（`dont` 里"装饰性渐变一律不用"、`tokens.colors.on-accent`、`shadow` 两级）
- **Needs new dependency**: none

**前置条件：先执行 `theme-tokens-v21.md`**（本计划取 `scheme.onPrimary` 新值后自动达标，无需额外色值；但 Meter 的效期分档需要 `AppColors` 现有 soft 色，均已存在）。

## Why

设计系统 v2.1 已宣布"装饰性渐变一律不用、阴影两级收敛"，但 App 里最显眼的三个组件还是 v2.0 渐变：中央 FAB（双色渐变 + 重投影 + 硬编码色值）、余量进度条（accent→gold 横向渐变）、首页周柱状图（冷柱渐变 + 热柱渐变 + 硬编码色值）。用户看到的是新旧两套语言混在一个界面。同时 FAB/热柱渐变末端的硬编码 `0xFFBE5E18` 属于被 v2.1 淘汰的旧强调色。

## Where

```dart
// lib/widgets/shell_scaffold.dart:173-188 — _AddFab（当前）
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFDE7931), Color(0xFFBE5E18)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFBE5E18).withValues(alpha: 0.65),
                blurRadius: 26,
                offset: const Offset(0, 14),
                spreadRadius: -8,
              ),
            ],
          ),
          child: Icon(Icons.add_rounded, color: scheme.onPrimary, size: 30),
```

```dart
// lib/widgets/meter.dart:34-41 — Meter 填充（当前）
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: box.maxWidth * v,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    scheme.primary,
                    Theme.of(context).extension<AppColors>()!.gold,
                  ]),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
```

```dart
// lib/features/home/home_widgets.dart:118-137 — WeekBars 柱体（当前）
                      Container(
                        height: 76 * (values[i] / maxV),
                        width: 22,
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(7)),
                          gradient: values[i] == 0
                              ? LinearGradient(colors: [
                                  scheme.surfaceContainerHighest,
                                  scheme.outlineVariant,
                                ])
                              : const LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                      Color(0xFFDE7931),
                                      Color(0xFFBE5E18)
                                    ]),
                        ),
                      ),
```

类头注释同样过期：`lib/widgets/shell_scaffold.dart:8`「中央渐变 FAB」、`lib/widgets/meter.dart:5`「accent→gold 渐变填充」。

## The fix

**FAB**（`lib/widgets/shell_scaffold.dart`）：渐变换纯色 `scheme.primary`，阴影降到 v2.1 pop 档（`onSurface 0.28 / blur 28 / offset(0,12) / spread -10`，与 TabBar 一致），图标色 `scheme.onPrimary`（主题计划后即 v2.1 深字）：

```dart
// target
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: scheme.primary,
            boxShadow: [
              BoxShadow(
                color: scheme.onSurface.withValues(alpha: 0.28),
                blurRadius: 28,
                offset: const Offset(0, 12),
                spreadRadius: -10,
              ),
            ],
          ),
          child: Icon(Icons.add_rounded, color: scheme.onPrimary, size: 30),
```

**Meter**（`lib/widgets/meter.dart`）：渐变换纯色 `scheme.primary`，并支持效期分档（design-system `semantic.expiry_days`）。新增可选参数 `color`，默认 `scheme.primary`：

```dart
// target — Meter 类新增字段
class Meter extends StatelessWidget {
  final double value; // 0-1
  final double height;
  final Color? color; // 效期分档纯色（accent/danger/gold/olive-text），默认 primary

  const Meter({super.key, required this.value, this.height = 6, this.color});
```

填充处替换：

```dart
// target
                decoration: BoxDecoration(
                  color: color ?? scheme.primary,
                  borderRadius: BorderRadius.circular(4),
                ),
```

**WeekBars**（`lib/features/home/home_widgets.dart`）：冷柱纯 `scheme.surfaceContainerHighest`，热柱纯 `scheme.primary`（消掉硬编码色）：

```dart
// target
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(7)),
                          color: values[i] == 0
                              ? scheme.surfaceContainerHighest
                              : scheme.primary,
                        ),
```

**注释同步**：`shell_scaffold.dart:8` 改为「四 Tab 悬浮胶囊 TabBar + 中央 FAB（design-system float_tabbar）」；`shell_scaffold.dart:90` 附近「中央 FAB：56x56 r20 accent 渐变」改为「中央 FAB：56x56 r20 accent 纯色」；`meter.dart:5` 改为「余量进度条：cream-2 槽 + 纯色填充（component_patterns.meter）」。

## Steps

1. `lib/widgets/shell_scaffold.dart`：替换 `_AddFab` 的 decoration（去渐变换纯色、阴影四参数照抄），更新第 8 行与第 90 行附近两处注释。
2. `lib/widgets/meter.dart`：加 `color` 字段与构造参数，填充 `gradient` 换 `color: color ?? scheme.primary`，更新第 5 行注释。
3. `lib/features/home/home_widgets.dart`：WeekBars 柱体 decoration 照「The fix」替换。
4. `flutter analyze`。
5. 热机重载看三处：首页 FAB、物品库卡片进度条、首页周柱状图。

## Check it

- `grep -c "LinearGradient" lib/widgets/shell_scaffold.dart lib/widgets/meter.dart lib/features/home/home_widgets.dart` → 三个文件各 0
- `grep -c "0xFFDE7931\|0xFFBE5E18" lib/widgets/shell_scaffold.dart lib/features/home/home_widgets.dart` → 两文件各 0
- `grep -c "final Color? color" lib/widgets/meter.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- `lib/features/expiring/` 各行的进度条调用点（分档纯色由调用方按需传 `color:`，本计划只提供参数；逐调用点接入属后续页面任务，避免一次改面过大）
- TabBar 的玻璃效果与阴影（v2.1 明确保留）
- `Meter` 的 `TweenAnimationBuilder` 动画（归 fix-meter-reduced-motion.md，那个计划会同时接 `MediaQuery.disableAnimationsOf`）

## STOP if

- `_AddFab` / `Meter` / `WeekBars` 的当前代码与引用不符（已被其他计划先改）。
- `Meter` 已存在 `color` 参数（跳过步骤 2 的字段新增，只做渐变替换）。

## When you're done

首页一眼望去：FAB 是干净的陶土橙方块、周柱图是纯色柱、物品卡进度条是纯色条——和 `doc/prototype/home.html` 打开的样子一致。
