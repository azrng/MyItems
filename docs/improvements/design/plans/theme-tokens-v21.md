# Fix: 主按钮文字太浅，标签和说明文字读不清（主题色未对齐 v2.1 原型）

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: 本项为补充评审（无目录文章），token 事实源为仓库 `design-system.yaml` 2.1.0 的 `tokens.colors` 与 `material3.light_scheme / dark_scheme`
- **Needs new dependency**: none

## Why

设计系统 v2.1 已把文字对比度全部提到 WCAG AA（≥4.5:1），但 `lib/core/theme/app_theme.dart` 仍是 v2.0 旧色：陶土橙底上配奶油白文字（2.87:1）、tag 强调文字 `onPrimaryContainer`（浅色 4.27:1）、辅助文字 `inkFaint`（浅色 2.9:1）、gold 系文字（3.6:1）。用户看到的是"主按钮文字发灰、占位文字几乎看不见"。这是所有其他色值相关计划的前提。

## Where

```dart
// lib/core/theme/app_theme.dart:130-137 — light ColorScheme（节选，当前值）
        primary: Color(0xFFDE7931), onPrimary: Color(0xFFFFF7EC),
        primaryContainer: Color(0xFFF8E4CF), onPrimaryContainer: Color(0xFFBE5E18),

// lib/core/theme/app_theme.dart:143-150 — dark ColorScheme（节选，当前值）
        primary: Color(0xFFE08A45), onPrimary: Color(0xFFFFF6EA),
        primaryContainer: Color(0xFF3D2D1B), onPrimaryContainer: Color(0xFFEF9E5D),
```

两处 ColorScheme 里都没有 `onSurfaceVariant`（缺失，chip label 等回退默认色）。

```dart
// lib/core/theme/app_theme.dart:44-45 — AppColors.light（当前值）
    goldTextOnSoft: Color(0xFF9C7313),
    inkFaint: Color(0xFFA3947C),

// lib/core/theme/app_theme.dart:55-56 — AppColors.dark（当前值）
    goldTextOnSoft: Color(0xFFE0B45E),
    inkFaint: Color(0xFF847761),
```

```dart
// lib/core/theme/app_theme.dart:115-118 — categoryColor 的 accent 分支（当前）
    case 'accent':
    default:
      // accent 系从 ColorScheme 取不到，这里通过主题扩展近似（与原型 t-org 一致）
      return (strong: const Color(0xFFBE5E18), soft: const Color(0xFFF8E4CF));
```

## The fix

全部取自 `design-system.yaml` 2.1.0 的 `material3.light_scheme / dark_scheme` 与 `tokens.colors`，逐字照抄：

light ColorScheme 三处变化：
- `onPrimary: Color(0xFFFFF7EC)` → `Color(0xFF3A2008)`
- `onPrimaryContainer: Color(0xFFBE5E18)` → `Color(0xFFA95117)`
- `onTertiary: Color(0xFFFFFFFF)` 保持不变；新增一行 `onSurfaceVariant: Color(0xFF6E6250),`（放在 `onSurface` 之后）

dark ColorScheme 两处变化：
- `onPrimary: Color(0xFFFFF6EA)` → `Color(0xFF2A1503)`
- 新增一行 `onSurfaceVariant: Color(0xFFBDB09A),`

AppColors.light 两处：
- `goldTextOnSoft: Color(0xFF9C7313)` → `Color(0xFF83600F)`
- `inkFaint: Color(0xFFA3947C)` → `Color(0xFF7E6F55)`

AppColors.dark 一处：
- `inkFaint: Color(0xFF847761)` → `Color(0xFF97896E)`
（`goldTextOnSoft` 深色值 `0xFFE0B45E` 不变）

categoryColor 的 accent 分支：
- `return (strong: const Color(0xFFBE5E18), soft: const Color(0xFFF8E4CF));`
- → `return (strong: const Color(0xFFA95117), soft: const Color(0xFFF8E4CF));`

同时把 `categoryColor` accent 分支上方那行旧注释「accent 系从 ColorScheme 取不到…」更新为「accent 系强调文字色取 v2.1 accent-deep，与原型 t-org 一致」。

## Steps

1. 打开 `lib/core/theme/app_theme.dart`，在 `_light` ColorScheme 中替换上述 2 个色值并新增 `onSurfaceVariant: Color(0xFF6E6250),` 一行（放在 `onSurface: Color(0xFF3D352A),` 的下一行）。
2. 在 `_dark` ColorScheme 中替换 `onPrimary` 并新增 `onSurfaceVariant: Color(0xFFBDB09A),` 一行（同样放在 `onSurface` 之后）。
3. 在 `AppColors.light` 中替换 `goldTextOnSoft`、`inkFaint` 两个值。
4. 在 `AppColors.dark` 中替换 `inkFaint` 值。
5. 在 `categoryColor` 的 `accent` 分支替换 strong 色值与注释。
6. 运行 `flutter analyze` 确认无新告警。

## Check it

- `grep -c "0xFFFFF7EC\|0xFFFFF6EA" lib/core/theme/app_theme.dart` → 0
- `grep -c "0xFFA95117" lib/core/theme/app_theme.dart` → 2（light onPrimaryContainer + categoryColor accent）
- `grep -c "onSurfaceVariant: Color" lib/core/theme/app_theme.dart` → 2
- `grep -c "0xFF7E6F55" lib/core/theme/app_theme.dart` → 1
- `grep -c "0xFF83600F" lib/core/theme/app_theme.dart` → 1
- `flutter analyze` 无新增告警

## Don't touch

- `doc/prototype/` 与 `design-system.yaml`（它们是本次的 token 来源，不要再改）
- 各 feature/widget 文件里对 `scheme.onPrimary` / `onPrimaryContainer` / `c.inkFaint` 的引用（45 处引用自动获得新值，无需改动）
- `lib/widgets/shell_scaffold.dart` 与 `lib/features/home/home_widgets.dart` 里的硬编码渐变色（归计划 fix-fab-meter-bars-flat-colors.md）
- 主题其他字段（字体、按钮、输入框等已有配置）

## STOP if

- `lib/core/theme/app_theme.dart` 的行号/内容与「Where」引用不符（文件已被其他任务修改）。
- 发现 `onSurfaceVariant` 已存在（说明有人先做了，跳过新增步骤并核对值是否为 `0xFF6E6250`/`0xFFBDB09A`）。
- `flutter analyze` 报出与本计划无关的新错误。

## When you're done

打开首页：主按钮「＋」和 FAB 图标变成深棕（更清晰），临期 tag、占位文字、gold 天数明显更易读；浅深两个模式各看一眼。
