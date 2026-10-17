# Fix: 关于页版本号是写死的，升级就过期

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/show-app-version
- **Needs new dependency**: `package_info_plus ^8.0.0`（读运行时版本与 build 号；不使用 Shorebird，无 patch 读取）

## Why

用户报问题时第一句就是"你什么版本？"——现在关于页的 `v2.0.0 · Build 1` 是硬编码字符串（`pubspec.yaml` 已升到 `2.0.0+1`，下个版本必忘同步）。从包信息运行时读取，版本号永远和安装包一致；bug 反馈、QA 回归都有据可查。

## Where

```dart
// lib/features/about/about_page.dart:33-39 — 当前（硬编码版本）
          Center(
            child: Text('v2.0.0 · Build 1',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: c.inkFaint)),
          ),
```

```yaml
# pubspec.yaml:4 — 版本事实源
version: 2.0.0+1
```

## The fix

按文章方案用 `package_info_plus` 运行时读取（无 Shorebird，跳过 patch 部分）。About 页是 `StatelessWidget`，版本读取是异步一次性加载——用 `FutureBuilder` 最贴合现有写法（不引入状态管理新概念）：

```dart
// target — about_page.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/common.dart';
```

替换版本 Text：

```dart
// target
          Center(
            child: FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, snap) {
                final info = snap.data;
                final label = info == null
                    ? '暖仓 WarmPantry'
                    : 'v${info.version} · Build ${info.buildNumber}';
                return Text(label,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: c.inkFaint));
              },
            ),
          ),
```

（`FontFeature.tabularFigures()` 防版本号跳动；`FontFeature` 由 material 重导出，无需新 import。`c` 是页面 build 里已有的 `AppColors`。）

`pubspec.yaml` dependencies 加：`package_info_plus: ^8.0.0` → `flutter pub get`。

## Steps

1. `pubspec.yaml` 加依赖 → `flutter pub get`。
2. `lib/features/about/about_page.dart`：加 `package_info_plus` import；版本 Text 换成 FutureBuilder 版本（照上）。
3. `flutter analyze`。
4. 验证：`flutter run` 打开「我的 → 关于我们」，显示 `v2.0.0 · Build 1`；把 `pubspec.yaml` 版本临时改成 `2.0.1+2` 再运行，页面显示 `v2.0.1 · Build 2`（验证后改回）。

## Check it

- `grep -c "PackageInfo" lib/features/about/about_page.dart` → 2
- `grep -c "package_info_plus" pubspec.yaml lib/features/about/about_page.dart` → 各 1
- `grep -c "v2.0.0 · Build 1" lib/features/about/about_page.dart` → 0
- `flutter analyze` 无新增告警

## Don't touch

- `pubspec.yaml` 的 `version:` 行（发布链路自增逻辑归 CI，本计划只读不写）
- 关于页其他区块（logo/slogan/联系邮箱）
- 「我的」页（文章建议位置是设置/关于页，关于页已有版本位，升级它即可）

## STOP if

- `pubspec.yaml` 已存在 `package_info_plus`（版本冲突时以现有版本为准适配 API）。
- `flutter pub get` 解析失败：报告，不要换包。

## When you're done

关于页的版本号永远和安装包同步——下次发版改一行 pubspec，页面自动跟上。
