/// App 内更新日志（in-app-changelog）：key 为 semver 三段，发布新版本时在
/// 最上面加一节即可；首装与同版本打开不展示。
class Changelog {
  Changelog._();

  /// 展示文案：面向用户说人话，不写内部技术细节；每条一行。
  static const Map<String, List<String>> entries = {
    '2.1.0': [
      '界面全面轻量化：更干净的配色、更清楚的文字',
      '底部弹层可以拖拽甩关了',
      '修了一批小问题，用起来更顺手',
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
