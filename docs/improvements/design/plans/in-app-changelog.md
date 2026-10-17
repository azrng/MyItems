# Fix: 升级后用户不知道新了什么

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/in-app-changelog
- **Needs new dependency**: `package_info_plus ^8.0.0`（读当前版本）；版本比较用 Dart 自带的字符串段比较即可——本 App 版本节奏是 `2.0.0 → 2.1.0` 的 semver 三段式，引入 `pub_semver` 包收益为负（多一个依赖只省 10 行代码）。此处对文章方案做最小裁剪：**内置 changelog 常量表 + 简易 semver 比较**，不引入 pub_semver。若你坚持原方案，STOP 并报告。

## Why

每次更新修了 bug、加了功能，用户打开 App 毫无感知——改善被埋没。升级后首次打开时自动弹一张"这次更新了什么"的清单（App 内弹层，非设置页静态文案），用户才知道你听了他们的反馈。

## Where

- 版本读取：`pubspec.yaml:4  version: 2.0.0+1`；`package_info_plus` 由 fix-version-indicator.md 引入（**前置**；若未执行，本计划 dependencies 里已含，重复声明无害）。
- 设置持久化：走既有 settings KV 表（`SettingKeys` + `SettingsController._write` 模式，见 `lib/providers/settings_provider.dart:113`），**不用** shared_preferences。
- 首启注入点：`lib/app.dart` 的 `_WarmPantryAppState`（`_bootstrap()` 在首帧后执行，`lib/app.dart:27-36`）；弹层宿主用 `showDialog`（居中卡片，符合"轻量确认"口径）。

## The fix

**1. 更新日志常量表**，新建 `lib/core/constants/changelog.dart`：

```dart
// target — 新文件
/// App 内更新日志（in-app-changelog）：key 为 semver 三段，发布新版本时在
/// 最上面加一节即可；首装与同版本打开不展示。
class Changelog {
  Changelog._();

  /// 展示文案：面向用户说人话，不写内部技术细节；每条一行。
  static const Map<String, List<String>> entries = {
    '2.1.0': [
      '界面全面轻量化：更干净的配色、更清楚的文字',
      '新增页面状态规范：加载、空数据、异常都有交代',
      '修复记录消耗后计数跳动的小问题',
    ],
    // 下一版本在这里继续加……
  };

  /// 列出 (lastSeen, current] 区间内全部条目（跨版本合并展示）。
  static List<String> unseenChanges({
    required String lastSeen,
    required String current,
  }) {
    int parse(String v) {
      final parts = v.split('.');
      final a = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
      final b = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
      final c = int.tryParse(parts.length > 2 ? parts[2] : '') ?? 0;
      return a * 10000 + b * 100 + c;
    }

    final last = parse(lastSeen);
    final cur = parse(current);
    final result = <String>[];
    for (final e in entries.entries) {
      final v = parse(e.key);
      if (v > last && v <= cur) result.addAll(e.value);
    }
    return result;
  }
}
```

**2. 持久化与触发**：`SettingKeys` 加 `seenChangelogVersion = 'seen_changelog_version'`。在 `SettingsController` 加公开读写：

```dart
// target — lib/providers/settings_provider.dart SettingsController 内新增
  /// 读取更新日志已读版本（in-app-changelog）。
  Future<String?> getSeenChangelogVersion() async {
    final m = await ref.read(inventoryRepositoryProvider).getAllSettings();
    return m[SettingKeys.seenChangelogVersion];
  }

  /// 标记更新日志已读到 currentVersion。
  Future<void> markChangelogSeen(String version) =>
      _write({SettingKeys.seenChangelogVersion: version});
```

**3. 首启触发弹层**：`lib/app.dart` 的 `_WarmPantryAppState`，`_bootstrap()` 末尾追加检查；当前版本从 `PackageInfo` 读：

```dart
// target — app.dart
import 'package:package_info_plus/package_info_plus.dart';
import 'core/constants/changelog.dart';

  Future<void> _bootstrap() async {
    final router = ref.read(appRouterProvider);
    await ref.read(notificationServiceProvider).init(
          onNotificationTap: (String payload) {
            if (payload.isNotEmpty) router.push(payload);
          },
        );
    await ref.read(inventoryActionsProvider).onAppStart();
    await _maybeShowChangelog();
  }

  /// 升级后首次打开：弹「这次更新了什么」（首装与同版本不弹）。
  Future<void> _maybeShowChangelog() async {
    try {
      final settings = ref.read(settingsProvider.notifier);
      final seen = await settings.getSeenChangelogVersion();
      final info = await PackageInfo.fromPlatform();
      await settings.markChangelogSeen(info.version);
      if (seen == null || seen == info.version) return; // 首装或已是最新
      final changes = Changelog.unseenChanges(lastSeen: seen, current: info.version);
      if (changes.isEmpty || !mounted) return;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Theme.of(ctx).colorScheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('这次更新了什么 ✨',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in changes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('· $line',
                      style: const TextStyle(
                          fontSize: 13.5, height: 1.6, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (_) {
      // 版本读取失败不影响启动
    }
  }
```

> `dialog` 里超长列表：changelog 条目按发布纪律 ≤5 条/版，跨多版本极端情况 Column 溢出风险低；为稳妥把 `content:` 的 `Column` 包 `Flexible(child: SingleChildScrollView(child: Column(...)))` 也可——二选一，执行者选后者更稳。

## Steps

1. `pubspec.yaml` 确认 `package_info_plus`（前置计划已加；没有则加 + `flutter pub get`）。
2. 新建 `lib/core/constants/changelog.dart`。
3. `lib/core/constants/app_constants.dart`：`SettingKeys` 加 `seenChangelogVersion`。
4. `lib/providers/settings_provider.dart`：`SettingsController` 加 `getSeenChangelogVersion` / `markChangelogSeen`。
5. `lib/app.dart`：`_bootstrap` 追加 `_maybeShowChangelog()`，新增该方法（照上，dialog content 用 Flexible+SingleChildScrollView 变体）。
6. `flutter analyze`；`flutter test`。
7. 验证：把 `pubspec.yaml` 版本改 `2.1.1`、changelog entries 加 `'2.1.1': ['测试条目']` → 运行 → 首启弹「这次更新了什么」；关闭再开不弹；改回版本与条目。

## Check it

- `grep -c "getSeenChangelogVersion\|markChangelogSeen" lib/providers/settings_provider.dart lib/app.dart` → settings_provider 2、app.dart 2
- `grep -c "seenChangelogVersion" lib/core/constants/app_constants.dart` → 1
- `grep -c "unseenChanges" lib/core/constants/changelog.dart lib/app.dart` → changelog 1、app 1
- `grep -c "_maybeShowChangelog" lib/app.dart` → 2
- `flutter analyze` 无新增告警；`flutter test` 全绿

## Don't touch

- `onboardingDone` 首启引导（首次安装由它管；本弹层对 `seen == null` 的首装直接静默记版本，两者不打架）
- 远端拉取 changelog 的文章扩展（个人自用 App 无服务端，只做内置表）
- `markOnboardingDone` 等既有设置方法

## STOP if

- `pubspec.yaml` 版本号格式不是 `x.y.z+n` 三段 semver（parse 逻辑假设三段）。
- `_bootstrap` 结构与引用不符（通知 init 被移走等）。

## When you're done

下次发版升级后第一次打开：一张轻卡片列出「这次更新了什么」，用户点「知道了」关掉——修复和新功能不再石沉大海。
