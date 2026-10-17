import 'package:haptic_feedback/haptic_feedback.dart' as hf;

/// 语义化触感封装（design-system animation.feedback.haptic_feedback）：
/// 成功写流水轻确认；失败与警告一律 warning，不使用 error 重震。
class Haptics {
  Haptics._();

  static bool? _canVibrate;

  static Future<void> _vibrate(hf.HapticsType type) async {
    try {
      _canVibrate ??= await hf.Haptics.canVibrate();
      if (_canVibrate ?? false) await hf.Haptics.vibrate(type);
    } catch (_) {
      // 触感失败不影响业务
    }
  }

  /// 成功写流水 / 表单保存成功
  static Future<void> success() => _vibrate(hf.HapticsType.success);

  /// Tab 切换 / chips 选择
  static Future<void> selection() => _vibrate(hf.HapticsType.selection);

  /// 开关切换 / 轻点
  static Future<void> light() => _vibrate(hf.HapticsType.light);

  /// 校验失败 / 操作失败提示
  static Future<void> warning() => _vibrate(hf.HapticsType.warning);

  /// 「✓ 用完归档」这类不可逆确认
  static Future<void> medium() => _vibrate(hf.HapticsType.medium);
}
