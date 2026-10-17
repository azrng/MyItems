# Fix: 空列表的提示太素，和原型对不上

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: 本项为补充评审（无目录文章），事实源为 `design-system.yaml` 2.1.0 `component_patterns.state_components.empty`（56px accent-soft 圆托 emoji）
- **Needs new dependency**: none

## Why

`EmptyState` 是 7 个列表页共用的空态组件，当前 emoji 是裸文字浮在页面上，原型 v2.1 给它定了"56px accent-soft 软底圆托"的构图。改一个共享组件，物品库/消耗/临期/归档/分类/位置 6 页 + 物品库筛选空态一起升级，这是性价比最高的一处美化。

## Where

```dart
// lib/widgets/common.dart:55-98 — EmptyState（当前 build 方法）
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).extension<AppColors>()!;
    // SingleChildScrollView 兜底：键盘弹出等空间不足时滚动而不是溢出
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 44)),
            const SizedBox(height: 12),
```

当前 7 处调用（无需改动，自动获得新视觉）：`grep -rn "EmptyState(" lib/features` 命中 archive/categories/consume/expiring/library/locations 6 文件 7 处。

## The fix

按 `component_patterns.state_components.empty`：56px 圆形容器、底色 `accent-soft`（= `scheme.primaryContainer`）、emoji 居中。同时把说明文字从 `inkFaint` 提到 `ink-soft` 等价物 `scheme.onSurfaceVariant`（v2.1 里空态说明是"可读信息"而非纯装饰；主题计划后该色即达标）。emoji 字号从 44 降到 26（容器内的视觉尺寸，对齐原型 `.empty-ico`）：

```dart
// target
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // SingleChildScrollView 兜底：键盘弹出等空间不足时滚动而不是溢出
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 空态圆托（component_patterns.state_components.empty：56px accent-soft 圆底）
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(emoji, style: const TextStyle(fontSize: 26)),
            ),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600)),
            ],
```

（`actionLabel`/`onAction` 按钮部分保持原样不动。）

`final c = Theme.of(context).extension<AppColors>()!;` 这一行如果方法内不再有其他 `c.` 引用则删除；先 grep 确认方法体内无 `c.inkFaint` 残留引用再删。

## Steps

1. `lib/widgets/common.dart`：按「The fix」替换 `EmptyState.build` 的前半段（圆托容器 + 说明文字色）。
2. 检查 `build` 方法体里是否还有 `c.` 引用：`grep -n "c\." lib/widgets/common.dart` 查看 `EmptyState` 范围；无引用则删除 `final c = ...` 行。
3. `flutter analyze`。
4. 清空搜索词打开物品库（空库状态）看效果；再切一个有筛选的空结果状态（"没有匹配的物品"）。

## Check it

- `grep -c "shape: BoxShape.circle" lib/widgets/common.dart` → EmptyState 内 1 处（若文件其他组件也有圆形则计数更多，属正常）
- `grep -c "onSurfaceVariant" lib/widgets/common.dart` → ≥1
- `flutter analyze` 无新增告警（尤其确认 `EmptyState` 内无未使用变量警告）

## Don't touch

- 7 个调用点的 emoji/文案参数（内容不动，只升级构图）
- `StatCard`、`SectionHeader` 等同文件其他组件
- `_emptyExpiling`（`lib/features/home/home_page.dart:124`）——它是行内轻提示不是页面级空态，原型里就是这个形态，保留

## STOP if

- `EmptyState` 已被其他人加了圆托容器（比对后跳过）。
- 调用点有传自定义 icon/widget 的重载需求（当前签名只有 emoji String，无此情况）。

## When you're done

打开物品库（空库）：篮子 emoji 坐在一个陶土橙软底圆托里，标题和引导按钮居中排布——和 `doc/prototype/states.html` 的 EMPTY 区块一个样子。
