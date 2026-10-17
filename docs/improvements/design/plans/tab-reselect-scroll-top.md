# Fix: 再点一次当前 Tab，页面不回顶部

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/bottom-nav-reselect
- **Needs new dependency**: none

## Why

四个主 Tab 都是长列表，用户滚到深处后想回顶部，原生习惯是再点一下当前 Tab——现在点了没反应（`shell.goBranch(i, initialLocation: true)` 只是重置分支栈，不滚列表）。Apple HIG 和 Material 都规范了这个行为。

## Where

Tab 点击处理在 `lib/widgets/shell_scaffold.dart:73-77`：

```dart
// lib/widgets/shell_scaffold.dart:70-77 — _TabItem onTap（当前）
                        _TabItem(
                          icon: _tabs[i].icon,
                          label: _tabs[i].label,
                          selected: current == i,
                          color: colors,
                          scheme: scheme,
                          onTap: () => shell.goBranch(
                            i,
                            initialLocation: i == shell.currentIndex,
                          ),
                        ),
```

四个 Tab 页的滚动体都没有自定义 `ScrollController`（已验证 `grep -rn "ScrollController(" lib/features/home|library|consume|mine` 为 0 命中），所以文章的"存 controller"方案需要先给各页滚动体挂上 controller。go_router `StatefulShellRoute.indexedStack` 下四页常驻内存（IndexedStack），controller 放shell 层静态持有安全。

## The fix

**第一步：shell 层持有四个 controller 并处理重选**（`lib/widgets/shell_scaffold.dart`）。go_router 提供 `shell.goBranch`；重选检测就在 `i == shell.currentIndex` 分支里：

```dart
// target — ShellScaffold 类内新增静态 controller
class ShellScaffold extends ConsumerWidget {
  final StatefulNavigationShell shell;

  const ShellScaffold({super.key, required this.shell});

  /// 四个主 Tab 页滚动体：重选 Tab 时滚回顶部（HIG/Material 规范行为）。
  /// IndexedStack 下页面常驻，controller 与 shell 同生命周期，无需 dispose。
  static final List<ScrollController> tabScrollControllers =
      List.generate(4, (_) => ScrollController());

  static void _onTabTap(StatefulNavigationShell shell, int i) {
    if (i == shell.currentIndex) {
      final sc = tabScrollControllers[i];
      if (sc.hasClients && sc.offset > 0) {
        sc.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    shell.goBranch(i, initialLocation: false);
  }
```

`_TabItem` 的 onTap 改为：

```dart
// target
                          onTap: () => _onTabTap(shell, i),
```

**第二步：四个页面滚动体挂 controller**（各页 `ListView` / `GridView` 增加 `controller:` 参数）：

```dart
// target — home_page.dart:29
        child: ListView(
          controller: ShellScaffold.tabScrollControllers[0],
          padding: ...
```

```dart
// target — library_page.dart:144（普通态网格）与 :307（多选态网格）都挂 [1]
      controller: ShellScaffold.tabScrollControllers[1],
```

```dart
// target — consume_page.dart:41
          controller: ShellScaffold.tabScrollControllers[2],
```

```dart
// target — mine_page.dart:35
          controller: ShellScaffold.tabScrollControllers[3],
```

library 页空态时不渲染网格（`EmptyState` 分支），`hasClients` 守卫已覆盖。

import：四个页面文件都加 `import '../../widgets/shell_scaffold.dart';`（当前均未引用，验证后添加）。

## Steps

1. `lib/widgets/shell_scaffold.dart`：ShellScaffold 加静态 `tabScrollControllers` 与 `_onTabTap`；`_TabItem.onTap` 换 `_onTabTap(shell, i)`。
2. `lib/features/home/home_page.dart:29`：ListView 加 `controller: ShellScaffold.tabScrollControllers[0],` + import。
3. `lib/features/library/library_page.dart:144 与 :307` 两处滚动体挂 `[1]` + import。
4. `lib/features/consume/consume_page.dart:41` 挂 `[2]` + import。
5. `lib/features/mine/mine_page.dart:35` 挂 `[3]` + import。
6. `flutter analyze`。
7. 验证：首页滚到底 → 点"首页" Tab → 平滑回顶；再点一次（已在顶部）→ 无动作无异常；切到物品库滚一下 → 切走再切回 → 位置保留（IndexedStack 不重置，符合预期）。

## Check it

- `grep -c "tabScrollControllers" lib/widgets/shell_scaffold.dart` → ≥2
- `grep -c "tabScrollControllers\[0\]" lib/features/home/home_page.dart` → 1（library 2、consume 1、mine 1 同理）
- `grep -c "import '../../widgets/shell_scaffold.dart'" lib/features/home/home_page.dart lib/features/library/library_page.dart lib/features/consume/consume_page.dart lib/features/mine/mine_page.dart` → 4
- `flutter analyze` 无新增告警

## Don't touch

- `shell.goBranch` 的跨 Tab 切换语义（`initialLocation` 仅在重选分支需要讨论，切换分支保持默认 `false` 与原行为等价——原来传的是 `i == shell.currentIndex`，重选分支现在被提前 return，因此直接传 `false`）
- 子页滚动（无 Tab 语义）
- 双击 FAB 之类的新交互（不在本规则范围）

## STOP if

- 某页滚动体已存在 `controller:`（说明结构变了，冲突时报告，不要覆盖他人 controller）。
- library 页搜索框存在且产品希望"已在顶部时聚焦搜索"——当前物品库搜索框是常驻可见的（不折叠），聚焦无收益，维持"只回顶"；若需扩展停下询问。

## When you're done

在物品库滚到 200 件开外，点一下"物品库" Tab：列表丝滑滚回顶部——就像抖音/微信那样。
