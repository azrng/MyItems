# Fix: 数字直接裸排，千位没有分隔

> Follow the steps in order. Run every check. If anything in "STOP if"
> happens, stop and report instead of improvising.

- **Link**: https://flutterpro.design/details/md/format-numbers-for-humans
- **Needs new dependency**: none（`intl` 已在依赖里：`pubspec.yaml:22  intl: ^0.20.2`）

## Why

应用是中文（`locale: zh_CN` 固定），当前所有数量是个位数到几十件，`Fmt.quantity` 处理小数很对；但「在库 86 件」这类计数一旦上量（千件囤货家庭、累计归档 1234 件、备份 1234567 字节）就是一长串裸数字。给"读作多少"的数字走 `NumberFormat`（zh 区域四位数起加千分位），"读作哪个"的序号（批次号 #1）不动。

## Where

数字展示的统一收口在 `lib/core/utils/formatters.dart` 的 `Fmt`：

```dart
// lib/core/utils/formatters.dart:49-59 — Fmt.quantity / bytes（当前）
  /// 数量展示：整数不带小数点，小数保留最多 2 位（如 12 / 0.5 / 7.25）
  static String quantity(double v) {
    if (v == v.roundToDouble()) {
      return v.round().toString();
    }
    var s = v.toStringAsFixed(2);
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
  }

  /// 文件大小
  static String bytes(int b) {
    if (b < 1024) return '${b}B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)}KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)}MB';
  }
```

大计数入口（调用 `StatCard value: '${stats.inStock}'` 等字符串插值处）：

```dart
// lib/features/home/home_page.dart:40 — 当前
                    value: '${stats.inStock}',
// 同文件 :50 '${stats.expiring}'、:59 '${stats.todayConsume}'
// lib/features/consume/consume_page.dart:89 — value: '${monthly.monthCount}'
```

## The fix

在 `Fmt` 里加一个千分位工具并接到两处（文章方案：`NumberFormat.decimalPatternDigits`，locale 跟随默认即 zh）：

```dart
// target — formatters.dart 顶部
import 'package:intl/intl.dart';

// target — Fmt 类新增
  /// 千分位计数（≥1000 显示 1,234；zh 区域分组符）。
  /// "读作多少"的数量用这个；序号/批次号等"读作哪个"的数字不用。
  static String count(num v) =>
      NumberFormat.decimalPatternDigits(decimalDigits: 0).format(v);
```

接入点（把会上量的计数换 `Fmt.count`；小数量 `Fmt.quantity` 语义不变）：

```dart
// target — home_page.dart 三张统计卡
                    value: Fmt.count(stats.inStock),
...
                    value: Fmt.count(stats.expiring),
...
                    value: Fmt.count(stats.todayConsume),
```

```dart
// target — consume_page.dart:89
                        value: Fmt.count(monthly.monthCount),
```

`Fmt.bytes` 顺带接（备份文件大小是典型大数）：

```dart
// target — bytes 方法整体替换
  /// 文件大小（千分位整数 + 一位小数）
  static String bytes(int b) {
    if (b < 1024) return '${count(b)}B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)}KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)}MB';
  }
```

（KB/MB 值恒 < 1024，千分位不触发，仅 B 级大文件受益。）

**不要**把 `Fmt.quantity` 改走千分位：它渲染「−1 袋 / 0.5 盒」这类操作数量，恒为小数值，加分隔符反而怪——文章规则"读作多少才格式化"在此的精确含义是**大计数**。

## Steps

1. `lib/core/utils/formatters.dart`：加 `intl` import 与 `Fmt.count`。
2. `lib/features/home/home_page.dart`：三处 `value:` 换 `Fmt.count(...)`（注意去掉 `${}` 后仍需字符串插值语义——`Fmt.count` 返回 String，直接赋值）。
3. `lib/features/consume/consume_page.dart:89`：同样替换。
4. `formatters.dart` 的 `bytes` 按 target 替换。
5. `flutter analyze`；跑既有测试 `flutter test`（`test/` 下有仓测试，确认 `Fmt.quantity` 未被误改导致断言失败）。

## Check it

- `grep -c "static String count" lib/core/utils/formatters.dart` → 1
- `grep -c "Fmt.count(" lib/features/home/home_page.dart lib/features/consume/consume_page.dart` → 3 / 1
- `grep -c "import 'package:intl/intl.dart'" lib/core/utils/formatters.dart` → 1
- `flutter analyze` 无新增告警；`flutter test` 全绿

## Don't touch

- `Fmt.quantity`（操作数量语义保持）
- 批次号 `#${batch.batchLabel}`（序号语义，不加千分位）
- 单价 `¥` 输入（`editor_page.dart` 是输入框不是展示，且价格仅记录不统计）

## STOP if

- `flutter test` 有断言失败且失败点在 `Fmt` 相关（说明有人已写过格式断言）：报告失败用例，不要改测试迁就。

## When you're done

在库破千时统计卡显示 `1,234`；备份页的文件大小一读就懂量级。
