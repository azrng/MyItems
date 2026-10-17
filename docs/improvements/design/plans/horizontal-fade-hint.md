# Fix: 临期横滑卡片和筛选 chips 看不出能左右滑

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/shader-mask
- **Needs new dependency**: none

## Why

首页临期横滑专区、四个页面的筛选 chips 都是横向列表，内容恰好摆满时没有任何"右边还有"的暗示——用户不知道能滑。给滚动方向的末端加一条渐隐羽化边，是最便宜的可滚动暗示（原型 `warmpantry.css` 里 chips 行也有同样的 mask 惯例）。

## Where

五处横向滚动列表（已核实全部无 `ShaderMask` 包裹）：

```dart
// lib/features/home/home_page.dart:76-84 — 首页临期横滑（当前）
              SizedBox(
                height: 132,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: expiring.length.clamp(0, 10),
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, i) =>
                      ExpiringCard(entry: expiring[i], now: now),
                ),
              ),
```

```dart
// lib/features/expiring/expiring_page.dart:86-99 — 分组 chips（当前）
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
// lib/features/archive/archive_page.dart:93-107 — 归档筛选 chips（当前，同构）
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
```

```dart
// lib/features/library/library_widgets.dart:233-238 — 分类 chips（当前）
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
```

```dart
// lib/features/item_detail/item_detail_page.dart:349-352 — 批次操作行（当前）
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
```

## The fix

新建共享组件（放 `lib/widgets/common.dart` 末尾），按文章的可复用形态收敛为"只给滚动末端羽化"（起端不羽化：用户刚看到列表起点，暗示只需指向"还有更多"的方向）：

```dart
// target — lib/widgets/common.dart 新增
/// 横向列表末端羽化：暗示"右边还有内容可滑"（component 惯例对齐原型 chips 渐隐）。
/// 纯 alpha 遮罩，浅深两套主题通用；内容实际可滚超出一屏时才有视觉意义。
class HorizontalEdgeFade extends StatelessWidget {
  final Widget child;

  const HorizontalEdgeFade({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (Rect bounds) {
        return const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0.0, 0.88, 1.0],
        ).createShader(bounds);
      },
      blendMode: BlendMode.dstIn,
      child: child,
    );
  }
}
```

五处调用点包一层（以首页临期为例，其余同构）：

```dart
// target — home_page.dart
              SizedBox(
                height: 132,
                child: HorizontalEdgeFade(
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: expiring.length.clamp(0, 10),
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, i) =>
                        ExpiringCard(entry: expiring[i], now: now),
                  ),
                ),
              ),
```

item_detail 的 `SingleChildScrollView` 同样包：`child: HorizontalEdgeFade(child: Row(...))`。

## Steps

1. `lib/widgets/common.dart`：末尾新增 `HorizontalEdgeFade`。
2. 五处调用点各包一层（每处只动包裹层，内部 ListView 参数零改动）；home/expiring/archive 已 import `common.dart`；**`library_widgets.dart` 与 `item_detail_page.dart` 当前没有 import common.dart，需新增 `import '../../widgets/common.dart';`**。
3. `flutter analyze`。
4. 验证：首页临期区放 ≥4 条数据（横向可滚），右缘出现约 12% 宽的羽化；chips 行超出屏宽时同样羽化；内容不满一屏时羽化不明显（正常，无暗示需求）。

## Check it

- `grep -c "HorizontalEdgeFade" lib/widgets/common.dart` → 2（类声明 + 构造行各含一次）
- `grep -c "HorizontalEdgeFade" lib/features/home/home_page.dart lib/features/expiring/expiring_page.dart lib/features/archive/archive_page.dart lib/features/library/library_widgets.dart lib/features/item_detail/item_detail_page.dart` → 五文件各 1
- `grep -c "import '../../widgets/common.dart'" lib/features/library/library_widgets.dart lib/features/item_detail/item_detail_page.dart` → 两文件各 1
- `flutter analyze` 无新增告警

## Don't touch

- 列表内边距与 item 构建逻辑（plan-horizontal-lists-edges.md 单独处理边距问题；两计划可先后执行，届时 `HorizontalEdgeFade` 包在最外层不变）
- 纵向列表（文章明确底部羽化是另一形态，本 App 纵向列表不需要）
- `categories_page`/`locations_page` 的 chips（分类数固定 8 个、位置 chips 在弹层内，实际不可滚或空间充足，无暗示需求）

## STOP if

- 某调用点结构与引用不符（已被其他计划先改包裹层）。
- 真机上发现羽化把卡片阴影也"洗掉"产生脏边（`dstIn` 对阴影 alpha 生效所致）：报告现象，不要自行改 blendMode。

## When you're done

首页临期卡片右缘一道淡淡的渐隐，手指自然就往左滑了；四个页面的筛选 chips 同样。
