import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/result.dart';
import '../../widgets/common.dart';
import '../../providers/actions.dart';
import '../../providers/inventory_providers.dart';
import '../../data/models/view_models.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/meter.dart';
import '../../widgets/tag.dart';

/// 首页私有组件：临期横滑卡 / 周柱图 / 最近入库行。

class ExpiringCard extends ConsumerWidget {
  final ExpiringEntry entry;
  final DateTime now;

  const ExpiringCard({super.key, required this.entry, required this.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final v = entry.view;
    final primary = v.primaryBatch;
    final label = entry.days < 0
        ? '已过期 ${-entry.days} 天'
        : entry.days == 0
            ? '今天到期'
            : '还剩 ${entry.days} 天';
    final locations = ref.watch(locationsProvider).value ?? const [];
    final locName =
        locations.where((l) => l.id == primary?.locationId).firstOrNull?.name;

    return InkWell(
      onTap: () => context.push('/item/${v.item.id}'),
      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      child: Container(
        width: 168,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(v.item.icon ?? '📦', style: const TextStyle(fontSize: 18)),
                const Spacer(),
                Tag.fromStatus(v.status, label, scheme, c),
              ],
            ),
            const Spacer(),
            Text(v.item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(
              '${locName ?? '未设位置'} · ${ExpiryHelper.contextLabel(
                opened: primary?.openedAt != null,
                openedAt: primary?.openedAt,
                openShelfLifeDays: primary?.openShelfLifeDays,
                expiryDate: primary?.expiryDate,
              )}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: c.inkFaint),
            ),
            if (v.percent case final percent?) ...[
              const SizedBox(height: 8),
              Meter(value: percent / 100),
            ],
          ],
        ),
      ),
    );
  }
}

/// 七日消耗柱状图（design-system chart_styles.bar_style）。
class WeekBars extends StatelessWidget {
  final List<int> values;
  final int total;

  const WeekBars({super.key, required this.values, required this.total});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final maxV = values.fold(1, (a, b) => a > b ? a : b);
    const labels = ['一', '二', '三', '四', '五', '六', '日'];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++) ...[
                Expanded(
                  child: Column(
                    children: [
                      // 有值柱最小 6px 立得住；零值柱画 2px 圆点基线，图表永远有"地平线"
                      AnimatedContainer(
                        duration: disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 400),
                        curve: Curves.easeOutCubic,
                        height: values[i] == 0
                            ? 2
                            : (76 * (values[i] / maxV)).clamp(6.0, 76.0),
                        width: values[i] == 0 ? 6 : 22,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                              values[i] == 0 ? 1 : 7),
                          color: values[i] == 0
                              ? scheme.outlineVariant
                              : scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(labels[i],
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: c.inkFaint)),
                    ],
                  ),
                ),
                if (i != 6) const SizedBox(width: 9),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('$total',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: scheme.onPrimaryContainer)),
              Text(' 件 / 本周',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.inkFaint)),
            ],
          ),
        ],
      ),
    );
  }
}

class RecentIntakeRow extends StatelessWidget {
  final LogView log;

  const RecentIntakeRow({super.key, required this.log});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locText =
        log.log.locationText == null ? '' : ' · ${log.log.locationText}';
    return InkWell(
      onTap: () => context.push('/item/${log.log.itemId}'),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Text(log.displayIcon, style: const TextStyle(fontSize: 18)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${log.displayName} · ${Fmt.relative(log.log.createdAt, DateTime.now())}$locText',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            Text('＋${Fmt.quantity(log.log.quantity)} ${log.log.unit}',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.onPrimaryContainer)),
          ],
        ),
      ),
    );
  }
}

/// 「记一笔」快速消耗弹层：首页直达记账，列出在库可消耗物品，一键 −1。
Future<void> showQuickConsumeSheet(BuildContext context) {
  return showAppSheet(
    context,
    child: Consumer(builder: (context, ref, _) {
      final views = ref.watch(activeViewsProvider);
      final consumables = views.where(ViewComposer.isConsuming).toList()
        ..sort((a, b) =>
            (b.lowRemaining ? 1 : 0).compareTo(a.lowRemaining ? 1 : 0));
      return AppBottomSheet(
        title: '记一笔 · 今天用了什么',
        body: consumables.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text('在库没有可消耗的物品，先用中央 ＋ 录入一件吧',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context)
                            .extension<AppColors>()!
                            .inkFaint)),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: consumables.length,
                  itemBuilder: (context, i) =>
                      _QuickLogRow(view: consumables[i]),
                ),
              ),
      );
    }),
  );
}

class _QuickLogRow extends ConsumerWidget {
  final LibraryItemView view;

  const _QuickLogRow({required this.view});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final unit = view.primaryBatch?.unit ?? '件';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(view.item.icon ?? '📦', style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(view.item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w800)),
                Text(
                  view.hasMixedUnits
                      ? view.remainingWithPercents
                      : '剩 ${view.percent}% · ${view.remainingLabel}',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: view.lowRemaining
                          ? scheme.onPrimaryContainer
                          : c.inkFaint),
                ),
              ],
            ),
          ),
          if (view.hasMixedUnits)
            TextButton(
              onPressed: () => _log(context, ref, unit),
              child: Text('−1 $unit'),
            )
          else
            InkWell(
              onTap: () => _log(context, ref, unit),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                // 触摸目标 48x48（design-system touch_target.minimum_android）
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.remove_rounded,
                    size: 22, color: scheme.onPrimaryContainer),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _log(BuildContext context, WidgetRef ref, String unit) async {
    final actions = ref.read(inventoryActionsProvider);
    // 清零会触发自动归档并移除本行，await 前缓存 messenger 保证反馈可见
    final messenger = ScaffoldMessenger.of(context);
    final result = await actions.consume(
        itemId: view.item.id,
        quantity: 1,
        unit: unit,
        source: LogSources.quickConsume);
    final receipt = result.dataOrNull;
    if (receipt != null) {
      final logId = receipt.logId;
      if (logId != null) {
        showUndoBarOn(messenger, '已消耗 ${Fmt.quantity(receipt.qty)} $unit',
            onUndo: () async {
          final undo = await actions.undoConsume(logId);
          if (undo.isFailure) {
            showToastOn(messenger, undo.errorMessage ?? '撤销失败');
          }
        });
      } else {
        showToastOn(messenger, '−${Fmt.quantity(receipt.qty)} $unit');
      }
    } else {
      showToastOn(messenger, result.errorMessage ?? '消耗失败');
    }
  }
}
