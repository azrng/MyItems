import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/haptics.dart';

/// 系统「减弱动态效果」开启时返回 true（design-system animation.reduced_motion）。
/// 所有自定义动效在 true 时必须直接呈现终值。
bool disableAnimationsOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// 区块标题：eyebrow 小标签 + 主标题 + 右侧动作（component_patterns.app_bar_tabs / 首页区块）。
class SectionHeader extends StatelessWidget {
  final String emoji;
  final String title;
  final String? action;
  final VoidCallback? onAction;

  const SectionHeader({
    super.key,
    required this.emoji,
    required this.title,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$emoji $title',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
          ),
          if (action != null)
            InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  action!,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.onPrimaryContainer),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 空状态：场景 emoji + 一句原因 + 引导主按钮（mobile_patterns.empty_state）。
class EmptyState extends StatelessWidget {
  final String emoji;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.emoji,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // SingleChildScrollView 兜底：键盘弹出等空间不足时滚动而不是溢出
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 空态圆托（component_patterns.state_components.empty：56px accent-soft 圆底）
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(emoji, style: const TextStyle(fontSize: 26)),
            ),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600)),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 子页骨架：返回钮 + 标题 + 右侧动作 + 滚动体（component_patterns.sub_head）。
class SubPage extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget body;
  final Widget? floatingActionButton;

  const SubPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.floatingActionButton,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  _BackButton(scheme: scheme),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w900)),
                  ),
                  ...actions,
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
      floatingActionButton: floatingActionButton,
    );
  }
}

class _BackButton extends StatelessWidget {
  final ColorScheme scheme;
  const _BackButton({required this.scheme});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).maybePop(),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Icon(Icons.arrow_back_rounded, size: 20, color: scheme.onSurface),
      ),
    );
  }
}

/// 三列统计卡（component_patterns.stat_card）。
class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final String? suffix;
  final VoidCallback? onTap;
  final bool alert;
  final bool isText; // 文本值（如「最常消耗」物品名）用小一号字重展示

  const StatCard({
    super.key,
    required this.label,
    required this.value,
    this.suffix,
    this.onTap,
    this.alert = false,
    this.isText = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final child = Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      decoration: BoxDecoration(
        color: alert ? scheme.primaryContainer : scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: TextStyle(
                  fontSize: 9.5,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w900,
                  color: c.inkFaint)),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              // Flexible 防止长文本值（最常消耗物品名）在窄卡内右溢出
              Flexible(
                child: Text(value,
                    maxLines: 1,
                    overflow: isText ? TextOverflow.ellipsis : TextOverflow.clip,
                    style: TextStyle(
                        fontSize: isText ? 14 : 26,
                        fontWeight: FontWeight.w700,
                        fontFeatures: isText
                            ? null
                            : const [FontFeature.tabularFigures()],
                        color: alert
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface)),
              ),
              if (suffix != null)
                Text(' ${suffix!}',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: c.inkFaint)),
            ],
          ),
        ],
      ),
    );
    if (onTap == null) return child;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(20), child: child);
  }
}

/// 表单开关行（component_patterns.switch_row）。
class SwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const SwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                if (subtitle != null)
                  Text(subtitle!,
                      style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600, color: c.inkFaint)),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: (v) {
              Haptics.light();
              onChanged(v);
            },
            activeTrackColor: c.olive,
          ),
        ],
      ),
    );
  }
}

/// 横向列表末端羽化：暗示"右边还有内容可滑"（惯例对齐原型 chips 渐隐）。
/// 纯 alpha 遮罩，浅深两套主题通用；内容可滚超出一屏时才有视觉意义。
class HorizontalEdgeFade extends StatelessWidget {
  final Widget child;

  const HorizontalEdgeFade({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (Rect bounds) {
        return const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0.0, 0.88, 1.0],
        ).createShader(bounds);
      },
      blendMode: BlendMode.dstIn,
      child: child,
    );
  }
}
