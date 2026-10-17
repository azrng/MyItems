# Fix: 填着表单点日期选择器，关掉后键盘又跳回来

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/unfocus-before-modal
- **Needs new dependency**: none

## Why

添加物品页有 5 个输入框，用户在备注里打完字去点「到期日期」按钮——选择器关闭后键盘又弹回来盖住半屏，用户明明已经"离开"那个输入框了。每次打开弹层/选择器前先解焦，键盘就安分了。注意文章明确：要用 `FocusManager.instance.primaryFocus?.unfocus()`，**不要用 `FocusScope.of(context).unfocus()`**（后者找的是最近 scope，不是真正聚焦的框）——而本仓库现有代码恰好全在用 `FocusScope`（editor/cloud_sync 3 处），本次新增的解焦一律用 `FocusManager`。

## Where

编辑页打开弹层/选择器的 4 处，且页面同时有 5 个 `TextFormField`（:439,447,530,578,846）：

```dart
// lib/features/editor/editor_page.dart:472-474 — 到期日期选择器（当前）
                                        onPressed: () async {
                                          final d = await showDatePicker(
                                            context: context,
```

```dart
// lib/features/editor/editor_page.dart:541-543 — 购买日期选择器（当前，同构）
                                            onPressed: () async {
                                              final d = await showDatePicker(
                                                context: context,
```

```dart
// lib/features/editor/editor_page.dart:670-675 — 拍照二选一弹层（当前）
  Future<void> _pickImage() async {
    if (_pickingImage) return;
    if (mounted) setState(() => _pickingImage = true);
    try {
      final source = await showAppSheet<ImageSource>(
```

```dart
// lib/features/editor/editor_page.dart:308-311 — 同名检查对话框（当前）
  Future<String?> _askSameName(List<Item> same) async {
    final scheme = Theme.of(context).colorScheme;
    final action = await showDialog<String>(
```

备份页坚果云表单也有 TextField（`cloud_sync_section.dart:564`）+ confirm 弹层（:133,153），同页可达，一并接入。

## The fix

每处打开弹层的语句前插一行（文章原样）：

```dart
// target — 通用插入行
FocusManager.instance.primaryFocus?.unfocus();
```

四个 editor 场景 + cloud_sync 两处 confirm 前各插一行。`editor_page.dart:198` 已有的 `FocusScope.of(context).unfocus()`（`_doSubmit` 里）**保持不动**——提交场景语义不同且已工作，本计划只管"开弹层前解焦"。

cloud_sync 两处插入位置示例：

```dart
// target — cloud_sync_section.dart:133 前
    FocusManager.instance.primaryFocus?.unfocus();
    final ok = await confirmDialog(
```

## Steps

1. `lib/features/editor/editor_page.dart`：4 处（:473 `showDatePicker`、:542 `showDatePicker`、:674 `showAppSheet`、:310 `showDialog`）的打开语句前各插一行 `FocusManager.instance.primaryFocus?.unfocus();`。
2. `lib/features/backup/cloud_sync_section.dart`：:133 与 :153 两处 `confirmDialog` 前各插一行。
3. `flutter analyze`。
4. 验证：备注框打字 → 点「到期日期」→ 选完日期 → 键盘不回来；坚果云表单填一半点「断开连接」确认框 → 同样不回弹。

## Check it

- `grep -c "FocusManager.instance.primaryFocus?.unfocus" lib/features/editor/editor_page.dart` → 4
- `grep -c "FocusManager.instance.primaryFocus?.unfocus" lib/features/backup/cloud_sync_section.dart` → 2
- `flutter analyze` 无新增告警

## Don't touch

- `editor_page.dart:198` 的 `FocusScope.of(context).unfocus()`（提交前收键盘，语义正确）
- `cloud_sync_section.dart:62,94` 的既有 `FocusScope` 调用（保存路径，非弹层开启路径）
- 消耗中心/物品库的弹层（打开时无聚焦输入框，无需解焦）

## STOP if

- 某处行号与引用不符（行号会因其他计划偏移，以"打开弹层的语句"为锚点定位；找不到锚点才停）。
- 解焦后弹层内输入框无法再聚焦（理论上不可能，若出现说明误伤 FocusScope，回查插入位置）。

## When you're done

录入物品时打完备注直接点日期：选择器关闭后键盘不再抢屏，表单干干净净铺在眼前。
