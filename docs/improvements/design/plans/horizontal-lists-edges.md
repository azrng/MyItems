# Fix: 横滑 chips 被页面边距截住，卡片没有贴边滑出屏幕

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/horizontal-list-padding
- **Needs new dependency**: none

## Why

页面级滚动体自带 `horizontal: 20` 页边距，里面的横滑 chips 第一枚从 20px 处开始、最后一枚在屏幕右 20px 处被"切断"——正确行为是整条 chips 触达屏幕物理边缘、自己携带 20px 内容边距，滑动时卡片能一路滑出屏外。这是原生 App 的肌肉记忆细节。

## Where

三处横滑列表外层有页面水平 padding（即外层 `ListView`/`Column` 在 20px padding 内渲染这些横向滚动体）：

```dart
// lib/features/expiring/expiring_page.dart:86-99 — 当前
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
                children: [
                  for (final chip in ExpireGroups.all)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _chipBtn(context, chip, scheme),
                    ),
                ],
              ),
            ),
```

```dart
// lib/features/archive/archive_page.dart:93-107 — 当前（同构）
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
```

```dart
// lib/features/library/library_widgets.dart:233-238 — 当前
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
```

外层 padding 证据：`expiring_page.dart` / `archive_page.dart` 的 `SubPage.body` 用 `padding: EdgeInsets.symmetric(horizontal: AppTheme.pagePadding)` 包裹内容（`grep -n "horizontal: AppTheme.pagePadding" lib/features/expiring/expiring_page.dart` 可见）；library 的 chips 在 `library_page.dart:98` 的 20px `Padding` 内。

首页临期横滑（`home_page.dart:76`）本身**已正确**：外层 `ListView` padding 作用于整页，但临期 `SizedBox` 是页面 `ListView` 的直接子项，页面级 padding 同样罩住它——它也需要同样处理。

## The fix

> **执行方式修订（2026-10-17 评审后）**：初版方案的 `Container(margin: 负值)` 在 Flutter 3.41 stable 会触发 `RenderPadding` 的 `isNonNegative` 断言崩溃，**不要使用负 margin**。以下为安全等价方案。

按文章规则"横向滚动体应触达屏幕边缘、自己携带内容边距"。安全做法：**把这四个横滑组件从"父级 padding 内的子项"改为"父级去掉该子项所受的横向约束"**——Flutter 里干净且无断言的实现是 `OverflowBox` 太重、`MediaQuery.removePadding` 不适用；**标准做法是 `Transform.translate` 同样不对**；最终采用文章原意的结构性做法：**把横滑组件的 `padding` 保留内容边距，同时给横滑组件本身设置负值无效，因此改用"父级局部去 padding"**：在页面布局里，横滑行单独提出来，不再位于带 `horizontal: 20` 的父容器内，而是作为页面级 `ListView` 的直接子项并自带全宽——对本仓库的具体落法：

四个目标位置分两类处理：

**A 类：横滑组件的直接父级就是页面 ListView 的 children（home 临期区）** —— 页面 `ListView` 的 padding 作用于每个子项的横轴约束，子项要逃逸只能收缩父级 padding。Flutter 提供了专门的组合子：`OverflowBox` 不适用；正确组件是 **`MediaQuery` 无关、无断言风险的 `UnconstrainedBox`**：

```dart
// target — home_page.dart 临期横滑（A 类写法）
            UnconstrainedBox(
              clipBehavior: Clip.none,
              child: SizedBox(
                width: MediaQuery.sizeOf(context).width,
                height: 132,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding),
                  itemCount: expiring.length.clamp(0, 10),
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, i) =>
                      ExpiringCard(entry: expiring[i], now: now),
                ),
              ),
            ),
```

`UnconstrainedBox` 去掉父级的横向 20px 约束，`SizedBox(width: 屏宽)` 恢复为全屏宽，`ListView.padding` 自带 20px 内容边距——滚动时卡片一路滑出物理屏幕边缘。

**B 类：横滑组件在 SubPage 的 `padding: horizontal 20` 容器内（expiring/archive chips）或 Column 的 Padding 内（library chips）** —— 同样用 `UnconstrainedBox` + 全宽 `SizedBox` 包裹（expiring/archive 外层是页面 `ListView` 的子项、library 外层是 `Padding` 内的 `Column` 子项，写法相同）：

```dart
// target — expiring/archive/library chips（B 类写法，以 expiring 为例）
            UnconstrainedBox(
              clipBehavior: Clip.none,
              child: SizedBox(
                width: MediaQuery.sizeOf(context).width,
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding),
                  children: [
                    for (final chip in ExpireGroups.all)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _chipBtn(context, chip, scheme),
                      ),
                  ],
                ),
              ),
            ),
```

library 的 `ListView.separated` 版本同构（`padding` 参数保留在 separated 上）。

item_detail 批次操作行在卡片内（非页面级 padding 环境），**不适用**，排除。

## Steps

1. `lib/features/expiring/expiring_page.dart:86-99`：`SizedBox` → `UnconstrainedBox` + 全宽 `SizedBox`（照 B 类写法）。
2. `lib/features/archive/archive_page.dart:93-107`：同构替换。
3. `lib/features/library/library_widgets.dart:233-238`：同构替换（`ListView.separated` 版本，padding 参数保留在 separated 上）。
4. `lib/features/home/home_page.dart:76-84`：临期 `SizedBox(height: 132)` → A 类写法，`ListView.separated` 增加 `padding: const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding)`。
5. `flutter analyze`。
6. 验证：expiring 页把"已开封超限"分组滑到最右，chip 能贴到屏幕物理右缘再滑出；首页临期卡片滑出屏幕边缘而不是停在 20px 线上。

## Check it

- `grep -c "UnconstrainedBox" lib/features/expiring/expiring_page.dart lib/features/archive/archive_page.dart lib/features/library/library_widgets.dart lib/features/home/home_page.dart` → 四文件各 1
- `grep -c "itemCount: expiring.length.clamp(0, 10)" lib/features/home/home_page.dart` → 1（结构未被破坏）
- `grep -rn "horizontal: -AppTheme.pagePadding" lib/features` → 0 命中（确认未走负 margin 死路）
- `flutter analyze` 无新增告警

## Don't touch

- `lib/features/item_detail/item_detail_page.dart` 的横滑操作行（容器在卡片内，无页面级 padding 问题）
- 页面级 padding 本身（`AppTheme.pagePadding = 20` 是全局口径）
- 纵向列表 padding

## STOP if

- 真机上 `UnconstrainedBox` 方案导致横向 overflow 黄黑条（特殊分屏下 `MediaQuery.sizeOf` 与父级宽不一致）：报告设备与分屏状态，不要自行加 `clipBehavior` 以外的处理。

## When you're done

筛选 chips 和临期卡片从屏幕物理边缘开始、滑动时一路滑出屏外——原生信息流的那种顺滑感。
