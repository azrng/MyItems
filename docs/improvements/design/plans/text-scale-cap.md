# Fix: 系统大字号下布局溢出错位

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/text-scale-factor
- **Needs new dependency**: none

> **口径说明**：`design-system.yaml accessibility.text_scale` 写的是"支持缩放至 1.3x 不截断"，那是指 *Flutter 侧布局要在 1.3x 下不破版*的验收口径；本计划是文章标准做法的全局封顶（1.1x），两者是"封顶策略 vs 布局验收"两个层面。执行后若产品要求真支持 1.3x，需按 design-system 的 FittedBox/省略保护逐页适配——超出本计划范围，届时另立任务。

## Why

把系统字体调到特大号的用户（常见于长辈用户），打开首页时统计卡数字会挤出卡片、按钮文字被截断。在 `MaterialApp.builder` 全局把缩放封顶到 1.1，既尊重无障碍偏好又不破版。

## Where

`lib/app.dart` 的 `MaterialApp.router`，当前没有 `builder`：

```dart
// lib/app.dart:41-59 — build 方法（当前）
    return MaterialApp.router(
      title: '暖仓 WarmPantry',
      debugShowCheckedModeBanner: false,
      // 界面文案全中文，选择器/弹窗固定中文，不随系统语言切换
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
    );
```

全仓库无任何 `textScaler` / `textScaleFactor` 引用（已验证 `grep -rn "textScaler|textScaleFactor" lib` 为 0 命中）。

## The fix

按文章方案，用 `MaterialApp.builder` 包一层 `MediaQuery`，`textScaler.clamp(maxScaleFactor: 1.1)`：

```dart
// target
    return MaterialApp.router(
      title: '暖仓 WarmPantry',
      debugShowCheckedModeBanner: false,
      // 界面文案全中文，选择器/弹窗固定中文，不随系统语言切换
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
      // 系统大字号封顶 1.1：尊重无障碍偏好同时防止布局溢出（design-system accessibility.text_scale）
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: mediaQuery.textScaler.clamp(maxScaleFactor: 1.1),
          ),
          child: child!,
        );
      },
    );
```

## Steps

1. 打开 `lib/app.dart`，在 `MaterialApp.router(...)` 参数列表末尾（`routerConfig: router,` 之后）加入 `builder:` 代码块。
2. 运行 `flutter analyze`。
3. 验证：`flutter run` 后在设备设置里把字体大小调到最大，打开首页/物品库/添加物品页，确认无 `RenderFlex overflow` 黄黑条、文字不截断。

## Check it

- `grep -c "textScaler" lib/app.dart` → 1
- `grep -c "maxScaleFactor: 1.1" lib/app.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- 各页面的字号常量（`fontSize: 12` 等）——封顶在全局层完成
- `MediaQuery` 其他字段（padding/viewInsets 不动，底部弹层避让依赖它们）

## STOP if

- `build` 方法结构与引用不符（`themeMode` 已被移走等）。
- 1.1 倍下仍有页面溢出：不要降到 1.0 自作主张，停下报告溢出的具体页面，等开发定夺（design-system 允许的关键数值区需要单独处理）。

## When you're done

把系统字体调到最大再打开 App：所有页面布局完好，文字比默认大一号但不破版。
