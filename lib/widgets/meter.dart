import 'package:flutter/material.dart';

/// 余量进度条：cream-2 槽 + 纯色填充（component_patterns.meter）。
class Meter extends StatelessWidget {
  final double value; // 0-1
  final double height;
  final Color? color; // 效期分档纯色（accent/danger/gold/olive-text），默认 primary

  const Meter({super.key, required this.value, this.height = 6, this.color});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clamped = value.clamp(0.0, 1.0);
    return SizedBox(
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: clamped),
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) {
            return LayoutBuilder(builder: (context, box) {
              return Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: box.maxWidth * v,
                    decoration: BoxDecoration(
                      color: color ?? scheme.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              );
            });
          },
        ));
  }
}
