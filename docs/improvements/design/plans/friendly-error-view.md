# Fix: 界面某处崩溃时用户看到一块死灰

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/friendly-error-view
- **Needs new dependency**: none

## Why

任何 widget 构建异常，release 包里用户看到的是一块灰色空白（debug 是红屏），既不知道发生了什么也不能自救。按文章换上品牌化的友好错误视图：发布版只说"出了点小问题"，debug 版附异常与堆栈；长按任意处复制完整错误（无按钮无提示，用户无感，但 QA/用户反馈时一按就有现场）。

## Where

全仓库无 `ErrorWidget.builder`（`grep -rn "ErrorWidget.builder" lib` 0 命中）。安装点在 `lib/main.dart`：

```dart
// lib/main.dart:8-11 — 当前
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dirs = await resolveAppDirectories();
```

## The fix

按文章复制 `FriendlyErrorView` 全套（文章提供完整可编译源码：`_FriendlyErrorViewState` / `_FullView` / `_CompactView` / `_Badge`（`StarBorder` 花形）/ `_DebugText`），存为 `lib/widgets/friendly_error_view.dart`，然后做三处品牌适配（其余照抄）：

1. **文案中文化**：Semantics label 与标题/副标题：

```dart
// target — 适配点（其余源码照文章）
          label: '这里出了点小问题，重启应用即可恢复。',
```

`_FullView` 标题 `'Something went wrong.'` → `'这里出了点小问题'`；`'Restarting the app should fix it.'` → `'重启应用即可恢复'`。

2. **配色**：文章用 `cs.primaryContainer` 底 + `onPrimaryContainer` 文字，本仓库 v2.1 后即"陶土橙软底 + 深棕字"，正好是品牌容器色——**不改**，直接继承主题。
3. **花形徽章**保留 `StarBorder`（SDK 内置，无新依赖），复制成功后 `!` 换 `✓` 的行为保留。

`main()` 安装（`runApp` 之前）：

```dart
// target — lib/main.dart
import 'widgets/friendly_error_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorWidget.builder = (details) => FriendlyErrorView(details: details);
  final dirs = await resolveAppDirectories();
```

文章源码里 `mainAxisAlignment: .center`、`type: .transparency` 等缩写句点是文章排版糖，落地写全 `MainAxisAlignment.center`、`MaterialType.transparency`；`import 'dart:async';`、`show kDebugMode`、`flutter/services.dart` 按源码保留。执行者以 `flutter analyze` 通过为准。

## Steps

1. `curl -s https://flutterpro.design/details/md/friendly-error-view` 取完整源码。
2. 新建 `lib/widgets/friendly_error_view.dart`，粘贴源码并完成三处适配（文案中文化、配色继承、SDK 全名写法）。
3. `lib/main.dart`：加 import 与 `ErrorWidget.builder` 一行（在 `ensureInitialized()` 之后）。
4. `flutter analyze`。
5. 验证（debug）：临时在任一页面 build 里抛异常（如 `throw StateError('test')`），热重载看到品牌化错误视图 → 长按 → `_copied` 状态切换；剪贴板里是异常+堆栈。验证后**删除临时代码**。

## Check it

- `grep -c "ErrorWidget.builder" lib/main.dart` → 1
- `grep -c "FriendlyErrorView" lib/widgets/friendly_error_view.dart lib/main.dart` → 文件内多 ≥1，main 1
- `grep -c "这里出了点小问题" lib/widgets/friendly_error_view.dart` → ≥1
- `flutter analyze` 无新增告警

## Don't touch

- `FlutterError.onError` / `PlatformDispatcher.onError`（全局异常日志上报是另一件事，本计划只管构建期错误视图）
- `runZonedGuarded`（同上）
- 任何页面代码

## STOP if

- 文章 URL 不可达拿不到源码：源码即计划主体，停下报告。
- 适配中发现 `StarBorder` 在当前 SDK 不可用（Flutter 3.10 以下）：把 `_Badge` 的 shape 退化为 `CircleBorder` 并在交付说明记录，其余继续。

## When you're done

故意弄坏一个 widget 试试：用户看到的是暖盘色卡片「这里出了点小问题」，长按一下错误就进了剪贴板——不再是死灰一块。
