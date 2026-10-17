# Fix: 底部弹层开合像机关，拖不动也甩不关

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/smooth-draggable-bottom-sheets
- **Needs new dependency**: none（方案纯 SDK：`PopupRoute` + `SpringSimulation` + `physics.dart`，全部内置）

## Why

App 的确认弹层、拍照二选一、开封信息、快捷再入库、新建分类/位置、提醒设置全走 `showModalBottomSheet`（经 `showAppSheet`），开合是固定时长的机械滑动，不能拖着走、甩不出去。design-system `animation.spring_physics` 本来就要求"底部弹窗使用弹簧动画"。按文章换成弹簧驱动的 `SpringSheetRoute`：跟手拖动、甩动速度带入弹簧、松手自然落位。

## Where

唯一入口 `lib/widgets/app_feedback.dart:45-53`：

```dart
// lib/widgets/app_feedback.dart:45-53 — 当前
Future<T?> showAppSheet<T>(BuildContext context, {required Widget child}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x7334291A),
    builder: (_) => child,
  );
}
```

8 处调用全部经此函数（`grep -rn "showAppSheet(" lib` = 8），**只改入口即可全量生效**，调用方零改动。

现有 `AppBottomSheet` 容器（同文件 :5-43）已提供圆角 28 + 安全区 padding + `viewInsetsOf` 键盘避让——键盘避让依赖 `MediaQuery.viewInsets`，而新 route 用 `Navigator.push` 后弹层仍在 MaterialApp 下，MediaQuery 可用，保留 `AppBottomSheet` 作为内容容器不变。

## The fix

按文章把 `showSpringBottomSheet` 全套源码复制进新文件 `lib/widgets/spring_sheet.dart`（文章提供完整可编译源码，此处不重抄全文，执行时从文章链接获取或按下面签名自检）。关键适配本仓库的三处差异：

1. **遮罩色**：文章默认 `Color(0x8A000000)`，本仓库现遮罩是 `Color(0x7334291A)`（暖棕）——把 `SpringSheetRoute.barrierColor` 改为 `const Color(0x7334291A)`。
2. **圆角与底色**：文章 `SheetContainer` 是白色 + 顶部 20 圆角；本仓库弹层是 `surfaceContainerLowest` + 顶部 28 圆角——`SheetContainer` 改为：

```dart
// target — SheetContainer.build 的颜色与圆角
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          child: child,
        ),
      ),
```

3. **入口收敛**：`showAppSheet` 改为转发到新实现，签名不变：

```dart
// target — app_feedback.dart
import 'spring_sheet.dart';

Future<T?> showAppSheet<T>(BuildContext context, {required Widget child}) {
  // 弹簧弹层（design-system spring_physics）：跟手拖拽 + 甩动速度带入弹簧
  return showSpringBottomSheet<T>(context, builder: (_) => child);
}
```

4. **键盘注意**：新 route 的 `buildPage` 用 `FractionalTranslation` 定位，内容含输入框的弹层（新建分类/位置表单）键盘弹出时 `AppBottomSheet` 的 `viewInsetsOf` padding 仍生效，弹层会被顶起——与现行为一致，无需额外处理；若实机发现被键盘顶出屏幕，属既有限制，报告不修。

文章源码中 `dynamic`/缩写句点语法（如 `type: .transparency`）是文章排版糖，落地时写全 `MaterialType.transparency`、`BorderRadius.vertical(...)` 等 SDK 全名——执行者以 `flutter analyze` 通过为准。

## Steps

1. 从文章链接拉取完整源码：`curl -s https://flutterpro.design/details/md/smooth-draggable-bottom-sheets`，取 `showSpringBottomSheet` 到 `_ClampedAnimation` 的整段。
2. 新建 `lib/widgets/spring_sheet.dart`，粘贴并按「The fix」改遮罩色、SheetContainer 圆角/底色、SDK 全名写法。
3. `lib/widgets/app_feedback.dart`：`showAppSheet` 函数体替换为转发（照上），加 import；`AppBottomSheet` 与 toast/undo 函数不动。
4. `flutter pub get`（无新依赖则跳过）→ `flutter analyze`。
5. 验证（真机/模拟器）：消耗中心点行弹「记录消耗」——上滑跟手、快速下甩直接关、慢拖半程松手回弹；「拍照/相册」二选一、新建分类、开封信息、提醒设置各开一次确认正常；`Esc`/点遮罩可关。

## Check it

- `grep -c "SpringSheetRoute" lib/widgets/spring_sheet.dart` → ≥2
- `grep -c "showSpringBottomSheet" lib/widgets/app_feedback.dart lib/widgets/spring_sheet.dart` → 两文件各 ≥1
- `grep -c "showModalBottomSheet" lib/widgets/app_feedback.dart` → 0
- `grep -c "0x7334291A" lib/widgets/spring_sheet.dart` → 1
- 8 处调用点文件未改动：`git diff --stat lib/features/` 不含弹层调用文件（除非有其他计划并行）
- `flutter analyze` 无新增告警

## Don't touch

- `confirmDialog` / `showDialog`（居中对话框，非底部弹层，文章明确不在范围）
- 全屏滚动型弹层（App 无此类弹层，若发现 `isScrollControlled` 用于全屏内容则该处改回旧路径并报告）
- `AppBottomSheet` 的 padding/避让逻辑

## STOP if

- 文章 URL 不可达导致拿不到源码：文章代码是计划的一部分，缺失即停，报告后等人工提供。
- 某个弹层在新 route 下内容溢出或手势冲突（如内含横向 ListView 的快捷再入库）：报告具体弹层，允许该处临时改回 `showModalBottomSheet` 并在交付说明记录。

## When you're done

消耗中心点任意一行：弹层带一点弹性涌上来，往下甩一指头它就顺着速度滑走——跟 iOS 相册一样的手感。
