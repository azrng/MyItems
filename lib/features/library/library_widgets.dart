import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/expiry_helper.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/result.dart';
import '../../widgets/common.dart';
import '../../widgets/expiry_date_picker.dart';
import '../../data/database/app_database.dart';
import '../../providers/actions.dart';
import '../../providers/inventory_providers.dart';
import '../../data/models/view_models.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/meter.dart';
import '../../widgets/tag.dart';
import 'library_state.dart';

/// 物品库私有组件：双列卡片 / 分类 chips / 位置与排序筛选行 / 选择弹层。

class ItemCard extends ConsumerWidget {
  final LibraryItemView view;

  const ItemCard({super.key, required this.view});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final v = view;
    final selecting = ref.watch(selectModeProvider);
    final selected = ref.watch(selectedIdsProvider).contains(v.item.id);
    final consumable = v.item.isConsumable;
    final unit = v.primaryBatch?.unit ?? '件';
    final stock = v.singleStock;
    final statusLabel =
        ExpiryHelper.statusLabel(v.status, v.effectiveExpiry, DateTime.now());

    // 入场弹跳：淡入 + 轻微上移 + scale 0.96→1（TweenAnimationBuilder 只在首帧播，
    // 滚动复用不重播，天然有界；减弱动态时零时长直接呈现）
    final card = InkWell(
      onTap: () {
        if (selecting) {
          // 必须赋新 Set：原地 add/remove 后回填同一实例，Riverpod 判 identical 不通知，UI 冻结
          final ids = ref.read(selectedIdsProvider);
          ref.read(selectedIdsProvider.notifier).state =
              selected ? ({...ids}..remove(v.item.id)) : ({...ids, v.item.id});
        } else {
          context.push('/item/${v.item.id}');
        }
      },
      onLongPress: selecting
          ? null
          : () {
              ref.read(selectModeProvider.notifier).state = true;
              ref.read(selectedIdsProvider.notifier).state = {v.item.id};
            },
      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 1.6 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (selecting)
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 18,
                    color: selected ? scheme.primary : c.inkFaint,
                  )
                else
                  Text(v.item.icon ?? '📦', style: const TextStyle(fontSize: 16)),
                Tag.fromStatus(v.status, statusLabel, scheme, c),
                if (v.hasOpened)
                  Tag('已开封',
                      bg: scheme.surfaceContainerHighest,
                      fg: scheme.onSurfaceVariant),
              ],
            ),
            const SizedBox(height: 8),
            Text(v.item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(
              '${v.category?.name ?? '未分类'}'
              '${v.item.spec == null ? '' : ' · ${v.item.spec}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: c.inkFaint),
            ),
            const Spacer(),
            const SizedBox(height: 8),
            if (stock != null) ...[
              Text.rich(TextSpan(
                text: Fmt.quantity(stock.remaining),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: ' $unit'
                        '${stock.percent < 100 ? ' · ${stock.percent}%' : ''}',
                    style: TextStyle(fontSize: 11, color: c.inkFaint),
                  ),
                ],
              )),
              const SizedBox(height: 6),
              Meter(value: stock.percent / 100),
            ] else
              Text(v.remainingWithPercents,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (v.lowRemaining)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Tag(stock == null ? '余量低' : '剩 ${stock.percent}% · 余量低',
                    bg: scheme.primaryContainer, fg: scheme.onPrimaryContainer),
              ),
            if (consumable && !selecting)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (v.hasMixedUnits)
                    TextButton(
                      onPressed: () => _quickConsume(context, ref),
                      child: Text('−1 $unit'),
                    )
                  else
                    _StepBtn(
                      icon: Icons.remove_rounded,
                      tooltip: '消耗 1 $unit${v.item.name}',
                      onTap: () => _quickConsume(context, ref),
                    ),
                  _StepBtn(
                    icon: Icons.add_rounded,
                    tooltip: '再次入库，${v.item.name}',
                    accent: true,
                    onTap: () => showQuickIntakeSheet(context,
                        item: v.item, primary: v.primaryBatch),
                  ),
                ],
              )
            else if (consumable)
              const SizedBox(height: kMinInteractiveDimension)
            else
              Text('耐用品 · 不参与消耗',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: c.inkFaint)),
          ],
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 350),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - t)),
          child: Transform.scale(scale: 0.96 + 0.04 * t, child: child),
        ),
      ),
      child: Semantics(selected: selecting ? selected : null, child: card),
    );
  }

  Future<void> _quickConsume(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(inventoryActionsProvider);
    final unit = view.primaryBatch?.unit ?? '件';
    // 清零会触发自动归档并移除本卡片，await 前缓存 messenger 保证反馈可见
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
        showToastOn(messenger, '−${Fmt.quantity(receipt.qty)} $unit 已记录');
      }
    } else {
      showToastOn(messenger, result.errorMessage ?? '消耗失败');
    }
  }
}

class _StepBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool accent;
  final VoidCallback onTap;

  const _StepBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      style: IconButton.styleFrom(
        minimumSize: const Size.square(kMinInteractiveDimension),
        backgroundColor:
            accent ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        foregroundColor:
            accent ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

/// 分类 chips 带计数（全部 / 🥕食品38 …）。
class CategoryChips extends ConsumerWidget {
  final List<Category> categories;

  const CategoryChips({super.key, required this.categories});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final views = ref.watch(activeViewsProvider);
    final selected = ref.watch(selectedCategoryProvider);
    final all = [null, ...categories.map((e) => e.id)];
    // 分类 chips（UnconstrainedBox 抵消父级 20px 水平约束，触达屏幕边缘）
    return UnconstrainedBox(
      clipBehavior: Clip.none,
      child: SizedBox(
        width: MediaQuery.sizeOf(context).width,
        height: 36,
        child: HorizontalEdgeFade(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding:
                const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
            itemCount: all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final id = all[i];
              final cat =
                  id == null ? null : categories.firstWhere((c) => c.id == id);
              final count = id == null
                  ? views.length
                  : views.where((v) => v.item.categoryId == id).length;
              final isSel = selected == id;
              final scheme = Theme.of(context).colorScheme;
              return InkWell(
                onTap: () =>
                    ref.read(selectedCategoryProvider.notifier).state = id,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isSel
                        ? scheme.onSurface
                        : scheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: isSel ? scheme.onSurface : scheme.outline),
                  ),
                  child: Text(
                    id == null
                        ? '全部 $count'
                        : '${cat?.icon ?? ''}${cat?.name ?? ''} $count',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: isSel
                          ? scheme.surfaceContainerLowest
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 位置筛选 + 排序切换行。
class FilterRow extends ConsumerWidget {
  const FilterRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final locations =
        ref.watch(locationsProvider).value ?? const <StorageLocation>[];
    final locationId = ref.watch(selectedLocationProvider);
    final sortMode = ref.watch(sortModeProvider);
    final locName = locationId == null
        ? null
        : locations.where((l) => l.id == locationId).firstOrNull?.name;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InkWell(
            onTap: () async {
              final picked = await pickLocationSheet(context, locations);
              if (picked != null) {
                ref.read(selectedLocationProvider.notifier).state = picked.id;
              }
            },
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: EdgeInsets.fromLTRB(12, locationId == null ? 7 : 0,
                  locationId == null ? 12 : 0, locationId == null ? 7 : 0),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                    color:
                        locationId == null ? scheme.outline : scheme.primary),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('📍', style: TextStyle(fontSize: 12)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      locName ?? '全部位置',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: locationId == null
                              ? scheme.onSurfaceVariant
                              : scheme.onPrimaryContainer),
                    ),
                  ),
                  if (locationId != null)
                    IconButton(
                      tooltip: '清除位置筛选',
                      onPressed: () => ref
                          .read(selectedLocationProvider.notifier)
                          .state = null,
                      icon: Icon(Icons.close_rounded,
                          size: 18, color: scheme.onPrimaryContainer),
                    ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: () => ref.read(sortModeProvider.notifier).state =
                sortMode == 0 ? 1 : 0,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: scheme.outline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                      sortMode == 0
                          ? Icons.schedule_rounded
                          : Icons.add_circle_outline_rounded,
                      size: 14,
                      color: c.inkFaint),
                  const SizedBox(width: 4),
                  Text(sortMode == 0 ? '到期时间 ↑' : '添加时间 ↓',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 位置单选弹层（返回选中的位置对象；含「全部位置」清空入口在调用方处理）。
Future<StorageLocation?> pickLocationSheet(
    BuildContext context, List<StorageLocation> locations) {
  return showAppSheet<StorageLocation>(
    context,
    child: AppBottomSheet(
      title: '选择存放位置',
      body: Column(
        children: [
          for (final l in locations.where((l) => l.isActive))
            ListTile(
              leading:
                  Text(l.icon ?? '📍', style: const TextStyle(fontSize: 18)),
              title: Text(l.name,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: Text(l.region,
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(context, l),
            ),
        ],
      ),
    ),
  );
}

/// 分类单选弹层（批量改分类用）。
Future<Category?> pickCategorySheet(
    BuildContext context, List<Category> categories) {
  return showAppSheet<Category>(
    context,
    child: AppBottomSheet(
      title: '改到哪个分类',
      body: Column(
        children: [
          for (final cat in categories)
            ListTile(
              leading:
                  Text(cat.icon ?? '🗂', style: const TextStyle(fontSize: 18)),
              title: Text(cat.name,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.pop(context, cat),
            ),
        ],
      ),
    ),
  );
}

/// 「＋」快捷再入库面板：预填上次规格，确认后新建批次（§4.3 / §4.6）。
/// [primary] 为该物品上次主批次，可为 null（无在库批次时按默认值预填）。
Future<void> showQuickIntakeSheet(BuildContext context,
    {required Item item, Batch? primary}) async {
  final qtyCtrl =
      TextEditingController(text: Fmt.exactQuantity(primary?.initialQuantity ?? 1));
  DateTime? expiry = primary?.expiryDate;
  final unit = primary?.unit ?? '件';
  final form = GlobalKey<FormState>();
  bool saving = false; // 提交防重：保存进行中禁用按钮

  await showAppSheet(
    context,
    child: AppBottomSheet(
      title: '再次入库 · ${item.name}',
      body: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('预填上次规格，保存为新批次',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).extension<AppColors>()!.inkFaint)),
            const SizedBox(height: 12),
            TextFormField(
              controller: qtyCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: '数量（$unit）',
              ),
              validator: (s) =>
                  (double.tryParse(s ?? '') ?? 0) <= 0 ? '请输入大于 0 的数量' : null,
            ),
            const SizedBox(height: 10),
            StatefulBuilder(
              builder: (context, setExpiry) => Row(
                children: [
                  Text('到期日期',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      final d = await showExpiryDatePicker(
                        context,
                        selectedDate: expiry,
                        allowYesterday: true,
                      );
                      // 必须 setState 刷新按钮文案，否则选完仍显示旧占位
                      if (context.mounted && d != null) setExpiry(() => expiry = d);
                    },
                    child:
                        Text(expiry == null ? '沿用上次（可改）' : Fmt.date(expiry!)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        StatefulBuilder(
          builder: (context, setBtn) => FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (!(form.currentState?.validate() ?? false)) return;
                    setBtn(() => saving = true);
                    final container = ProviderScope.containerOf(context);
                    final actions = container.read(inventoryActionsProvider);
                    // 保存成功会 pop 本弹层，反馈统一走根 messenger
                    final messenger = ScaffoldMessenger.of(context);
                    final result = await actions.saveIntake(
                      existingItemId: item.id,
                      name: item.name,
                      categoryId: item.categoryId,
                      icon: item.icon,
                      isConsumable: item.isConsumable,
                      reminderEnabled: item.reminderEnabled,
                      locationId:
                          (primary?.locationId ?? item.lastLocationId ?? ''),
                      quantity: double.parse(qtyCtrl.text),
                      unit: unit,
                      expiryDate: expiry,
                      spec: item.spec,
                    );
                    if (result is Success) {
                      if (context.mounted) {
                        Navigator.pop(context);
                        showToastOn(messenger, '已再入库，账记上了 🧾');
                      }
                    } else {
                      // 失败保留弹层供修改重试，并明确报错而非静默
                      setBtn(() => saving = false);
                      showToastOn(messenger, result.errorMessage ?? '入库失败，请重试');
                    }
                  },
            child: saving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('确认入库'),
          ),
        ),
      ],
    ),
  );
}
