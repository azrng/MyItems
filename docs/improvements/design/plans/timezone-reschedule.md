# Fix: 换了时区/夏令时切换后，每日摘要提醒在错的时间响

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/timezone-change
- **Needs new dependency**: none（`flutter_timezone ^3.0.1` 与 `timezone ^0.10.0` 已在依赖：`pubspec.yaml:23-24`；KV 存储用既有 settings 表，不需要 shared_preferences）

## Why

每日摘要通知走 `flutter_local_notifications` 的 `zonedSchedule`：插件把 `TZDateTime` 换算成一个固定的 UTC 时刻交给系统，**系统只记得这个时刻，不记得"每天 20:30 本地时间"**。用户出差换时区，或夏令时切换（ offsets 变了），提醒就在错的时间响。修复 = 在时区名或 UTC 偏移变化时重挂全部通知。

## Where

`lib/data/services/notification_service.dart` 当前初始化与调度：

```dart
// lib/data/services/notification_service.dart:28-46 — init（当前）
  Future<void> init({
    required void Function(String payload) onNotificationTap,
  }) async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    // 频道随通知详情自动注册，无需单独 createChannel
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('app_icon'),
      ),
      onDidReceiveNotificationResponse: (r) => onNotificationTap(r.payload ?? ''),
    );
    _ready = true;
  }
```

```dart
// lib/data/services/notification_service.dart:95-99 — _tz（当前）
  tz.TZDateTime _tz(DateTime t) {
    final local = tz.local;
    return tz.TZDateTime.from(t, local);
  }
```

关键缺口：
1. `tzdata.initializeTimeZones()` 后从未 `setLocalLocation`——`tz.local` 落在 UTC，`_tz()` 换算出的"本地时间"本身就是错的（当前真机"通知准时"是因为 `DateTime` 构造的 wall-clock 经 `TZDateTime.from` 转 UTC 后恰好等值——仅在设备时区为 UTC+8 且不跨夏令时时成立）。
2. 无时区变化检测与重挂。

App 生命周期钩子当前为 0（`grep -rn "AppLifecycleListener|WidgetsBindingObserver" lib` 0 命中）；调度参数在 `InventoryActions._rescheduleNotifications()`（`lib/providers/actions.dart`，`grep -n "_rescheduleNotifications" lib/providers/actions.dart` 可见）。

## The fix

**第一步：init 时定位真实时区。** 文章方案 + 现有依赖 `FlutterTimezone`：

```dart
// target — notification_service.dart 新增 import
import 'package:flutter_timezone/flutter_timezone.dart';

// target — init 内 tzdata.initializeTimeZones() 之后插入
    // 定位设备真实时区（不 setLocalLocation 时 tz.local 落在 UTC，跨时区/夏令时即错）
    final localName = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localName.identifier));
```

（`flutter_timezone 3.x` 返回 `TimezoneInfo`，取 `.identifier`；若实装时 API 返回纯 String 则直接 `tz.getLocation(localName)`——以 `flutter analyze` 为准，两行写法二选一。）

**第二步：时区指纹检测 + 重挂。** 存储复用 settings KV 表（key 进 `SettingKeys`）：

```dart
// target — lib/core/constants/app_constants.dart SettingKeys 内新增
  // 时区指纹（timezone-change 检测：名 + UTC 偏移）
  static const lastTzName = 'last_tz_name';
  static const lastTzOffset = 'last_tz_offset';
```

```dart
// target — notification_service.dart 新增方法
  /// 时区/时钟变化检测：名或 UTC 偏移变了就 cancelAll + 重挂（调用方负责提供重挂参数）。
  /// 返回 true 表示执行过重挂。
  Future<bool> handleClockShift({
    required Future<void> Function() reschedule,
    required Future<Map<String, String> Function(Map<String, String>)> readWriteSettings,
  }) async {
    final name = tz.local.name;
    final offset = tz.TZDateTime.now(tz.local).timeZoneOffset.inMilliseconds;

    final m = await readWriteSettings((current) => current); // 只读
    final lastName = m[SettingKeys.lastTzName];
    final lastOffset = int.tryParse(m[SettingKeys.lastTzOffset] ?? '');
    final changed = lastName != null && (lastName != name || lastOffset != offset);

    if (changed) {
      await cancelAll();
      await reschedule();
    }

    // 记录本次指纹（首次只记录不重挂）
    await readWriteSettings((current) => {
          ...current,
          SettingKeys.lastTzName: name,
          SettingKeys.lastTzOffset: '$offset',
        });
    return changed;
  }
```

**第三步：App 打开与 resume 时执行。** `lib/app.dart` 的 `_WarmPantryAppState` 加 `AppLifecycleListener`：

```dart
// target — app.dart 状态类内
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onResume: _onResume,
  );

  Future<void> _onResume() async {
    final actions = ref.read(inventoryActionsProvider);
    await actions.handleClockShiftIfNeeded();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
```

`InventoryActions` 桥接方法（参数从自身已知的 settings/摘要构建器组装）：

```dart
// target — lib/providers/actions.dart 新增
  /// 时区/时钟变化时重挂每日摘要（timezone-change 规则）。
  Future<void> handleClockShiftIfNeeded() {
    final notifications = _ref.read(notificationServiceProvider);
    return notifications.handleClockShift(
      reschedule: _rescheduleNotifications,
      readWriteSettings: (fn) async {
        final repo = _ref.read(inventoryRepositoryProvider);
        final current = await repo.getAllSettings();
        final next = fn(current);
        await repo.setSettings(
            next.map((k, v) => MapEntry(k, v.toString())));
        return next.map((k, v) => MapEntry(k, v.toString()));
      },
    );
  }
```

> **执行者提示**：`readWriteSettings` 的签名以"读全量 → 变换 → 写回 → 返回全量"为契约；实际落地时若发现 `SettingsController` 已有更顺的 KV 读写口子（`_write` 是私有的），允许把桥接改为在 `SettingsController` 上加一个公开方法 `Future<Map<String,String>> transform(Map<String,String> Function(Map<String,String>) fn)`——这是对既有封装的合规扩展，不是绕过。

`_rescheduleNotifications` 当前签名（`grep -n "_rescheduleNotifications" lib/providers/actions.dart` 确认，若为 `Future<void> Function()` 直接用；若返回 void 则包一层 `() async => _rescheduleNotifications()`）。

## Steps

1. `lib/data/services/notification_service.dart`：init 加 `setLocalLocation` 两行；新增 `handleClockShift` 方法。
2. `lib/core/constants/app_constants.dart`：`SettingKeys` 加 `lastTzName` / `lastTzOffset`。
3. `lib/providers/actions.dart`：加 `handleClockShiftIfNeeded` 桥接（按执行者提示适配）。
4. `lib/app.dart`：加 `AppLifecycleListener`（onResume 调桥接）+ `dispose`。
5. `flutter analyze`；`flutter test`（既有通知相关测试若有 mock tz，需过）。
6. 真机验证：开每日摘要 → 杀进程改系统时区（如 UTC+9）→ 打开 App（冷启走 init、resume 走 listener）→ 通知中心里的既排通知时间应平移 1 小时（`adb shell dumpsys notification --noredact | grep -A2 daily_summary` 或锁屏预览观察）。

## Check it

- `grep -c "setLocalLocation" lib/data/services/notification_service.dart` → 1
- `grep -c "handleClockShift" lib/data/services/notification_service.dart lib/providers/actions.dart lib/app.dart` → 各 ≥1
- `grep -c "lastTzName" lib/core/constants/app_constants.dart` → 1
- `grep -c "AppLifecycleListener" lib/app.dart` → 1
- `flutter analyze` 无新增告警；`flutter test` 全绿

## Don't touch

- `rescheduleSummaries` 的调度逻辑本身（变化后重挂用的就是它）
- 通知渠道、权限申请（`requestPermission`/`_exactAvailable`）
- `_afterChange` 的 `_rescheduleNotifications()` 防抖路径（数据变更触发的重挂不变）

## STOP if

- `flutter_timezone` 返回类型与两种写法都不匹配（版本 API 差异）。
- `handleClockShiftIfNeeded` 需要 `_rescheduleNotifications` 之外的重挂源（说明摘要调度还有第二入口，报告入口清单）。
- 真机验证发现 `tz.local.name` 与系统时区不一致（`setLocalLocation` 未生效）：报告设备与系统版本。

## When you're done

用户飞到另一个时区打开 App：摘要提醒自动改约到新时区的同一个本地时间——"每天 20:30"承诺不再因飞行破产。
