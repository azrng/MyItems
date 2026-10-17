# Fix: 临期/归档页的筛选 chips 点了不滚动到可见位置

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/tab-visibility
- **Needs new dependency**: none

## Why

临期页有 5 个分组 chips（全部/24小时内/3天内/7天内/已开封超限）、归档页 5 个筛选 chips，都是自建横滑 chips（不是 Material `TabBar`，不自带 ensureVisible）。选中靠后的 chip 时它在屏幕外，用户看不到选中了什么。给每个 chip 挂 GlobalKey，选中时 `Scrollable.ensureVisible` 滚到居中。

## Where

两处自建 chips（均已核实无 `Scrollable.ensureVisible` / `TabBar`）。两页状态类同为 `ConsumerState`（`_ExpiringPageState extends ConsumerState<ExpiringPage>`、归档页同构），模式一致：给每个 chip 包 GlobalKey，选择变化时 `Scrollable.ensureVisible(context, alignment: 0.5)`：

## The fix

按文章方案，给每个 chip 包 GlobalKey，选择变化时 `Scrollable.ensureVisible(context, alignment: 0.5)`。两页状态结构不同（expiring 是 StatefulWidget `setState`，archive 是 ConsumerStatefulWidget），各自在状态类内实现，模式相同：

```dart
// target — expiring_page.dart 状态类内新增
  /// 分组 chips 的可见性 key：选中后滚到视口中央（tab-visibility 惯例）
  final Map<String, GlobalKey> _chipKeys = {
    for (final chip in ExpireGroups.all) chip: GlobalKey(),
  };

  void _selectChip(String chip) {
    setState(() => _chip = chip);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final keyContext = _chipKeys[chip]?.currentContext;
      if (keyContext == null) return;
      Scrollable.ensureVisible(
        keyContext,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
    });
  }
```

chips 构建处给每个 chip 挂 key 并换 onTap：

```dart
// target — expiring chips 行
                  for (final chip in ExpireGroups.all)
                    Padding(
                      key: _chipKeys[chip],
                      padding: const EdgeInsets.only(right: 8),
                      child: _chipBtn(context, chip, scheme),
                    ),
```

`_chipBtn` 的 `onTap` 从 `setState(() => _chip = chip)` 改为 `_selectChip(chip)`。

archive 页当前选中值可能为 `null`（"本月"），用 index 作 key：

```dart
// target — archive_page.dart 状态类内新增（模式同上，key 按 index）
  late final List<GlobalKey> _chipKeys =
      List.generate(ArchiveFilterChips.all.length + 1, (_) => GlobalKey());

  void _selectChip(int index) {
    setState(() => _filter = index == 0 ? null : ArchiveFilterChips.all[index - 1]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final keyContext = _chipKeys[index].currentContext;
      if (keyContext == null) return;
      Scrollable.ensureVisible(
        keyContext,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
    });
  }
```

> **注意**：archive 页当前的选中字段名/类型需先读实际代码（上方 `_filter` 为示意）。执行时先 `grep -n "_filter\|selected" lib/features/archive/archive_page.dart` 确认真实字段，把 `_selectChip` 的赋值行改写为该字段的真实赋值语句，其余保持模式不变。

chips 构建处：`for (var i = 0; i < chips.length; i++)` 循环改写（若当前是 for-in），给 `Padding` 挂 `key: _chipKeys[i]`，`onTap` 走 `_selectChip(i)`。

**执行者提示**：本计划只规定了模式与 expiring 页的完整代码；archive 页选中字段的真实名称以现场代码为准，赋值一行自行适配——这不是自由发挥，是字段名对齐。

## Steps

1. `lib/features/expiring/expiring_page.dart`：加 `_chipKeys` + `_selectChip`；chips 行挂 key；`_chipBtn` onTap 改走 `_selectChip`。
2. `lib/features/archive/archive_page.dart`：先读当前选中字段，按上述模式加 keys + `_selectChip`，chips 构建改 index 循环挂 key。
3. `flutter analyze`。
4. 验证：临期页选"已开封超限"（最右），chips 条自动滚动让它居中可见；归档页选"值得回购 ⭐"同样。

## Check it

- `grep -c "Scrollable.ensureVisible" lib/features/expiring/expiring_page.dart lib/features/archive/archive_page.dart` → 两文件各 1
- `grep -c "_chipKeys" lib/features/expiring/expiring_page.dart lib/features/archive/archive_page.dart` → 各 ≥3
- `flutter analyze` 无新增告警

## Don't touch

- `library_widgets.dart` 的分类 chips（8 类 + 全部，横向通常放得下；且它由 Riverpod 状态驱动、跨组件 setState 模式不同，收益低）
- chips 的视觉样式
- Material `TabBar` 使用处（无，均自建）

## STOP if

- archive 页选中状态不在该 StatefulWidget 内（如由 provider 驱动）：此时模式改为监听 provider 变化的 `ref.listen` + ensureVisible——超出演示代码，停下报告实际结构。

## When you're done

临期页点最后一个分组：整条 chips 自动滑过去，选中的 chip 稳稳停在屏幕中间。
