import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/expiry_helper.dart';

/// r8 小圆角 tag（design-system component_patterns.tag）。
class Tag extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;

  const Tag(this.text, {super.key, required this.bg, required this.fg});

  /// 由效期状态映射 tag 色阶。
  factory Tag.fromStatus(
      ExpiryStatus s, String text, ColorScheme scheme, AppColors c) {
    switch (s) {
      case ExpiryStatus.expired:
      case ExpiryStatus.urgent:
        return Tag(text,
            bg: scheme.errorContainer, fg: scheme.onErrorContainer);
      case ExpiryStatus.warning:
        return Tag(text,
            bg: scheme.primaryContainer,
            fg: scheme.brightness == Brightness.light
                ? scheme.onPrimary
                : scheme.onPrimaryContainer);
      case ExpiryStatus.attention:
        return Tag(text, bg: c.goldSoft, fg: c.goldTextOnSoft);
      case ExpiryStatus.safe:
        return Tag(text, bg: c.oliveSoft, fg: c.oliveText);
      case ExpiryStatus.none:
        return Tag(text,
            bg: scheme.surfaceContainerHighest, fg: scheme.onSurfaceVariant);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style:
            TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: fg),
      ),
    );
  }
}
