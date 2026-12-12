import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../../providers/actions.dart';
import '../../data/models/view_models.dart';
import '../../core/utils/result.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/meter.dart';

/// 消耗中心私有组件：今日卡 / 记录消耗弹层 / 用完归档确认 / 日分组时间线。

class TodayCard extends StatelessWidget {
  final int count;
  final int streak;

  const TodayCard({super.key, required this.count, required this.streak});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        // 渐变取主题 token：浅色与原硬编码值一致，深色模式自动落深暖底
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, scheme.surfaceContainerLowest],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('今天已记录 $count 笔消耗',
                    style:
                        const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text(
                  streak >= 3
                      ? '连续记录 $streak 天 🔥 手感正顺'
                      : streak > 0
                          ? '连续记录 $streak 天，别断啦'
                          : '记上第一笔，就是好开始',
                  style: TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w700, color: c.inkFaint),
                ),
              ],
            ),
          ),
          if (count > 0)
            // 「今日已记」小印章（今日盖戳动效，design-system count_bump）
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 1.25, end: 1),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutBack,
              builder: (context, v, child) =>
                  Transform.scale(scale: v, child: child),
              child: Transform.rotate(
                angle: -0.12,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.onPrimaryContainer, width: 1.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('今日已记',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: scheme.onPrimaryContainer)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「记录消耗」底部弹层（§5.4 完整交互）。
Future<void> showConsumeSheet(BuildContext context, LibraryItemView v) async {
  if (v.stockByUnit.isEmpty) return;
  await showAppSheet(context, child: _ConsumeForm(view: v));
}

class _ConsumeForm extends ConsumerStatefulWidget {
  final LibraryItemView view;

  const _ConsumeForm({required this.view});

  @override
  ConsumerState<_ConsumeForm> createState() => _ConsumeFormState();
}

class _ConsumeFormState extends ConsumerState<_ConsumeForm> {
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();
  late String _unit = widget.view.stockByUnit.keys.first;
  double _qty = 1;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _setAmount(double value) {
    _qty = value;
    _qtyCtrl.text = Fmt.quantity(value);
    _error = null;
  }

  Widget _choice(String label, bool selected, VoidCallback select) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: scheme.onSurface,
      checkmarkColor: scheme.surfaceContainerLowest,
      labelStyle: TextStyle(
        color: selected && !_saving
            ? scheme.surfaceContainerLowest
            : scheme.onSurfaceVariant,
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: _saving ? null : (_) => select(),
    );
  }

  Future<void> _submit(double effective) async {
    if (_saving || effective <= 0) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final unit = _unit;
    final actions = ref.read(inventoryActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final note = _noteCtrl.text.trim();
    final result = await actions
        .consume(
          itemId: widget.view.item.id,
          quantity: effective,
          unit: unit,
          source: LogSources.manual,
          note: note.isEmpty ? null : note,
        )
        .onError<Exception>((error, stack) => const Failure('记录失败，请重试'));
    final receipt = result.dataOrNull;
    if (receipt == null) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = result.errorMessage ?? '记录失败，请重试';
        });
      }
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
    if (!messenger.mounted) return;
    final amount = '${Fmt.quantity(receipt.qty)} $unit';
    final logId = receipt.logId;
    if (logId != null) {
      showUndoBarOn(messenger, '已消耗 $amount', onUndo: () async {
        final undo = await actions.undoConsume(logId);
        if (undo.isFailure && messenger.mounted) {
          showToastOn(messenger, undo.errorMessage ?? '撤销失败');
        }
      });
    } else {
      showToastOn(messenger, '已记录 −$amount');
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final stock = v.stockByUnit[_unit]!;
    final over = _qty > stock.remaining;
    final effective = over ? stock.remaining : _qty;
    final after = stock.remaining - effective;
    final afterPercent = ExpiryHelper.remainingPercent(after, stock.initial);
    final scheme = Theme.of(context).colorScheme;
    return AppBottomSheet(
      title: '记录消耗 · ${v.item.name}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (v.hasMixedUnits) ...[
            const Text('消耗单位'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final unit in v.stockByUnit.keys)
                  _choice(unit, _unit == unit, () {
                    if (_unit == unit) return;
                    setState(() {
                      _unit = unit;
                      _setAmount(1);
                    });
                  }),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(
                  child: Text('剩余 ${stock.label}',
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w800))),
              Text('扣减后 $afterPercent%',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimaryContainer)),
            ],
          ),
          const SizedBox(height: 6),
          Meter(value: afterPercent / 100),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in <double>[1, 0.5, if (_unit == 'ml') 15])
                _choice('−${Fmt.quantity(preset)} $_unit', _qty == preset,
                    () => setState(() => _setAmount(preset))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _qtyCtrl,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '自定义用量（$_unit）',
              errorText: _qty <= 0 ? '用量必须大于 0' : null,
              helperText: over ? '超出剩余量，将按剩余封顶' : null,
            ),
            onChanged: (s) => setState(() {
              final value = double.tryParse(s);
              _qty = value != null && value.isFinite && value > 0 ? value : 0;
              _error = null;
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            enabled: !_saving,
            decoration: const InputDecoration(labelText: '备注（选填）'),
          ),
          const SizedBox(height: 10),
          Text(
              '扣减后剩余 ${Fmt.quantity(after)} $_unit',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).extension<AppColors>()!.inkFaint)),
        ],
      ),
      actions: [
        if (_error != null)
          Semantics(
              liveRegion: true,
              child: Text(_error!, style: TextStyle(color: scheme.error))),
        FilledButton(
          onPressed: _qty <= 0 || _saving ? null : () => _submit(effective),
          child: Text(
              _saving ? '记录中…' : '确认消耗 −${Fmt.quantity(effective)} $_unit'),
        ),
      ],
    );
  }
}

/// 「✓ 用完」二次确认（含告别语）。
Future<void> showFinishSheet(
    BuildContext context, WidgetRef ref, LibraryItemView v) async {
  final days = DateTime.now().difference(v.item.createdAt).inDays.clamp(0, 99999);
  final ok = await confirmDialog(
    context,
    title: '「${v.item.name}」用完了吗？',
    content: '这件物品将从库存移除并写入消耗记录。\n\n'
        '🌿 这件物品陪伴了你 ${days < 1 ? '不到 1' : days} 天，谢谢它。',
    confirmText: '用完归档',
    danger: true,
  );
  if (!ok) return;
  final result =
      await ref.read(inventoryActionsProvider).finishItem(v.item.id);
  if (context.mounted) {
    if (result is Success<int>) {
      showToast(context, '已归档 · 陪伴了 ${result.data} 天 👋');
    } else {
      showToast(context, '操作失败，请重试');
    }
  }
}

/// 日分组时间线段落。
class DayGroupSection extends StatelessWidget {
  final DateTime day;
  final List<LogView> logs;

  const DayGroupSection({super.key, required this.day, required this.logs});

  static const _typeIcons = {
    LogTypes.intake: '＋',
    LogTypes.consume: '−',
    LogTypes.archive: '✓',
    LogTypes.open: '⭘',
    LogTypes.adjust: '≒',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(Fmt.dayGroup(day, DateTime.now()),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
        ),
        Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            children: [
              for (var i = 0; i < logs.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 14, endIndent: 14, color: scheme.outlineVariant),
                _row(context, logs[i], c, scheme),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _row(BuildContext context, LogView l, AppColors c, ColorScheme scheme) {
    final sign = l.log.type == LogTypes.intake
        ? '＋${Fmt.quantity(l.log.quantity)} ${l.log.unit}'
        : l.log.type == LogTypes.consume
            ? '−${Fmt.quantity(l.log.quantity)} ${l.log.unit}'
            : l.log.type == LogTypes.adjust
                ? '≒ ${Fmt.quantity(l.log.quantity)} ${l.log.unit}'
                : '';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Text(_typeIcons[l.log.type] ?? '·',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: l.log.type == LogTypes.consume
                        ? scheme.onPrimaryContainer
                        : c.inkFaint)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(l.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w800)),
                    ),
                    if (sign.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(sign,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: scheme.onPrimaryContainer)),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${l.log.source}'
                  '${l.log.locationText == null ? '' : ' · ${l.log.locationText}'}'
                  '${l.log.note == null ? '' : ' · ${l.log.note}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10.5, fontWeight: FontWeight.w600, color: c.inkFaint),
                ),
              ],
            ),
          ),
          Text(Fmt.time(l.log.createdAt),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.inkFaint)),
        ],
      ),
    );
  }
}
