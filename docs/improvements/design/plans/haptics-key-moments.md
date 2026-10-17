# Fix: 记了一笔、开了个开关，手里没有一点反馈

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/haptic-feedback
- **Needs new dependency**: `haptic_feedback ^0.2.0`（提供 success/warning/error/selection 等语义化震动；Flutter 内置 `HapticFeedback` 只有 light/medium/heavy/selectionClick 四种粗粒度，表达不了"成功/警告/错误"的差别。文章方案即使用此包）

## Why

记一笔消耗、保存表单、开关自动备份——操作成功后只有视觉 toast，手里是"哑"的。design-system `animation.feedback.haptic_feedback` 已写明口径（成功写流水轻震动、失败与警告不震动），但现状只有 `lib/providers/actions.dart:39` 一处 `HapticFeedback.lightImpact()`。补齐关键节点的触感，App 才"在手里活着"。

## Where

现有触感（仅一处）：

```dart
// lib/providers/actions.dart:36-44 — 当前
  Future<Result<T>> _afterChange<T>(Future<Result<T>> action,
      {bool haptic = true}) async {
    final result = await action;
    if (result is Success<T>) {
      if (haptic) HapticFeedback.lightImpact();
      _onDataChanged();
    }
    return result;
  }
```

无触感的关键节点（已核实调用点）：
- Tab 切换：`lib/widgets/shell_scaffold.dart:73-77`（`shell.goBranch` 处）
- 表单提交成功：`lib/features/editor/editor_page.dart:243`（'已保存'）、`:283`（'已入库 🧾'）
- 开关切换：`lib/widgets/common.dart:284`（`SwitchRow` 的 `Switch(onChanged:)`）
- 撤销条（错误/警告路径）：`lib/widgets/app_feedback.dart` 的 `showUndoBar/showToast` 不区分语义，触感应由**调用方**在错误分支触发，不在 toast 函数内（否则正常 toast 也会震）

## The fix

按文章方案引入 `haptic_feedback` 包 + `HapticsHelper` 封装（`canVibrate` 只查一次），语义映射遵循 design-system 口径：

| 时刻 | 类型 |
|---|---|
| 写流水成功（入库/消耗/归档/校正/保存编辑） | `success`（替换现 lightImpact） |
| Tab 切换 | `selection` |
| Switch 开关 | `light` |
| 表单校验失败 / 操作失败 toast | `warning` |
| 「✓ 用完归档」确认 | `medium` |

新建 `lib/core/utils/haptics.dart`：

```dart
// target — 新文件
import 'package:haptic_feedback/haptic_feedback.dart';

/// 语义化触感封装（design-system animation.feedback.haptic_feedback）：
/// 成功写流水轻确认；失败与警告一律 warning，不使用 error 重震。
class Haptics {
  Haptics._();

  static bool? _canVibrate;

  static Future<void> _vibrate(HapticsType type) async {
    try {
      _canVibrate ??= await Haptics.canVibrate();
      if (_canVibrate ?? false) await Haptics.vibrate(type);
    } catch (_) {
      // 触感失败不影响业务
    }
  }

  /// 成功写流水 / 表单保存成功
  static Future<void> success() => _vibrate(HapticsType.success);

  /// Tab 切换 / chips 选择
  static Future<void> selection() => _vibrate(HapticsType.selection);

  /// 开关切换 / 轻点
  static Future<void> light() => _vibrate(HapticsType.light);

  /// 校验失败 / 操作失败提示
  static Future<void> warning() => _vibrate(HapticsType.warning);

  /// 「✓ 用完归档」这类不可逆确认
  static Future<void> medium() => _vibrate(HapticsType.medium);
}
```

接入点改动：

```dart
// target — actions.dart:39 替换
      if (haptic) Haptics.success();
```

```dart
// target — shell_scaffold.dart _onTabTap 开头（tab-reselect 计划的方法；未执行该计划时放 onTap lambda 开头）
  static void _onTabTap(StatefulNavigationShell shell, int i) {
    Haptics.selection();
    if (i == shell.currentIndex) { ... }
```

```dart
// target — editor_page.dart:243 与 :283 的成功 toast 前
        if (mounted) { Haptics.success(); showToast(context, '已保存'); }
```

```dart
// target — common.dart SwitchRow
          Switch(
            value: value,
            onChanged: (v) {
              Haptics.light();
              onChanged?.call(v);
            },
            activeTrackColor: c.olive,
          ),
```

editor 校验失败三处（`editor_page.dart:201,205,210` 的 `showToast(context, '请选择分类')` 等）前加 `Haptics.warning();`。

`pubspec.yaml` dependencies 加：`haptic_feedback: ^0.2.0`，随后 `flutter pub get`。

## Steps

1. `pubspec.yaml` 加依赖 → `flutter pub get`。
2. 新建 `lib/core/utils/haptics.dart`。
3. `lib/providers/actions.dart`：`_afterChange` 内替换为 `Haptics.success()`（保持 `haptic:false` 的 undo 分支不变），加 import。
4. `lib/widgets/shell_scaffold.dart`：Tab 点击处加 `Haptics.selection()`。
5. `lib/widgets/common.dart`：`SwitchRow` 的 `onChanged` 包 `Haptics.light()`。
6. `lib/features/editor/editor_page.dart`：两处成功 toast 前加 `Haptics.success()`；三处校验失败 toast 前加 `Haptics.warning()`。
7. `flutter analyze`；真机验证（模拟器无震动马达，需真机）。

## Check it

- `grep -c "Haptics\." lib/providers/actions.dart lib/widgets/shell_scaffold.dart lib/widgets/common.dart lib/features/editor/editor_page.dart` → 1/1/1/5
- `grep -c "haptic_feedback" pubspec.yaml` → 1
- `flutter analyze` 无新增告警
- 真机：记一笔（success 震）、切 Tab（selection 轻点）、开开关（light）、空表单提交（warning）

## Don't touch

- `lib/providers/actions.dart` 里 `haptic: false` 的撤销分支（撤销是"纠正"不是新成功，保持无震动）
- `showToast/showUndoBar` 函数签名（触感归调用方，避免正常提示误震）
- iOS 侧 `UIImpactFeedbackGenerator` 相关原生配置（包自带）

## STOP if

- `flutter pub get` 因网络/版本解析失败：报告，不要改用其他震动包。
- 真机上发现 success 震感过重（主观）：报告现象，不要自行改映射表。

## When you're done

真机上记完一笔：toast 弹出的同时手里"嗒"一声轻确认——记上了的感觉实了。
