import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/database/app_database.dart';
import '../../providers/actions.dart';
import '../../providers/core_providers.dart';
import '../../providers/inventory_providers.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/common.dart';
import '../../widgets/shell_scaffold.dart';
import 'library_state.dart';
import 'library_widgets.dart';

/// 物品库（requirement.md §5.3，双列网格 + 筛选 + 批量操作）。
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchCtrl.clear();
    ref.read(searchQueryProvider.notifier).state = '';
  }

  void _clearFilters() {
    FocusScope.of(context).unfocus();
    _clearSearch();
    ref.read(selectedCategoryProvider.notifier).state = null;
    ref.read(selectedLocationProvider.notifier).state = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final views = ref.watch(filteredLibraryViewsProvider);
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final locations =
        ref.watch(locationsProvider).value ?? const <StorageLocation>[];
    final inStock = ref.watch(activeViewsProvider).length;
    final spots = ref.watch(storageSpotCountProvider);
    final selecting = ref.watch(selectModeProvider);
    final selectedIds = ref.watch(selectedIdsProvider);
    final query = ref.watch(searchQueryProvider);
    final categoryId = ref.watch(selectedCategoryProvider);
    final locationId = ref.watch(selectedLocationProvider);
    final hasFilters =
        query.trim().isNotEmpty || categoryId != null || locationId != null;

    // 筛选后的列表由 Provider 计算；此处兜底搜索框回显
    if (_searchCtrl.text != query) {
      _searchCtrl.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length));
    }

    // 多选模式的返回键拦截挂在 ShellScaffold（分支页 PopScope 拦不住系统返回）
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppTheme.pagePadding, 12, AppTheme.pagePadding, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text('物品库 📦',
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w900)),
                  ),
                  Text('$inStock 件 · $spots 个存放点',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.inkFaint)),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: '分类管理',
                    onPressed: () => context.push('/categories'),
                    icon: const Icon(Icons.grid_view_rounded, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: scheme.surfaceContainerLowest,
                      foregroundColor: scheme.onSurfaceVariant,
                      side: BorderSide(color: scheme.outlineVariant),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      visualDensity: VisualDensity.standard,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // 搜索 + 分类 chips + 位置/排序
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.pagePadding),
              child: TextField(
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onChanged: (v) =>
                    ref.read(searchQueryProvider.notifier).state = v,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索词',
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: _clearSearch,
                        ),
                  hintText: '搜索名称 / 备注 / 存放位置…',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 6),
            CategoryChips(categories: categories),
            const SizedBox(height: 6),
            const FilterRow(),
            const SizedBox(height: 4),
            // §5.3 操作提示文案
            if (views.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.pagePadding),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(selecting ? '轻点卡片可选中或取消选择' : '轻点卡片查看详情，长按可多选',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: c.inkFaint)),
                ),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: AnimatedSwitcher(
                duration: disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                child: views.isEmpty
                    ? EmptyState(
                        key: const ValueKey('empty'),
                        emoji: hasFilters ? '🔎' : '🧺',
                        title: hasFilters ? '没有匹配的物品' : '还没有物品',
                        subtitle: hasFilters
                            ? '试试其他关键词、分类或存放位置'
                            : '点击下方 ＋ 添加第一件，把囤货安排明白',
                        actionLabel: hasFilters ? '清除筛选' : '去添加物品',
                        onAction: hasFilters
                            ? _clearFilters
                            : () => context.push('/editor'),
                      )
                    : RefreshIndicator(
                        notificationPredicate: (notification) =>
                            !selecting &&
                            defaultScrollNotificationPredicate(notification),
                        color: Theme.of(context).colorScheme.primary,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .surfaceContainerLowest,
                        onRefresh: () async {
                          await ref
                              .read(inventoryRepositoryProvider)
                              .getAllSettings(); // 触发流重查即可，数据本身是响应式
                          await Future.delayed(
                              const Duration(milliseconds: 300));
                        },
                        child: ListView.separated(
                          key: const ValueKey('grid'),
                          controller: ShellScaffold.tabScrollControllers[1],
                          padding: EdgeInsets.fromLTRB(
                              AppTheme.pagePadding,
                              4,
                              AppTheme.pagePadding,
                              118 + MediaQuery.viewPaddingOf(context).bottom),
                          itemCount: (views.length + 1) ~/ 2,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, row) {
                            final first = row * 2;
                            // 每行只测量两个卡片，按较高者对齐，给换行标签和大字号留足空间。
                            return IntrinsicHeight(
                              child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                        child: ItemCard(
                                            key: ValueKey(views[first].item.id),
                                            view: views[first])),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: first + 1 < views.length
                                            ? ItemCard(
                                                key: ValueKey(
                                                    views[first + 1].item.id),
                                                view: views[first + 1])
                                            : const SizedBox.shrink()),
                                  ]),
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
      // 多选模式下常驻：未选中时也显示，提供「取消」退出多选的出口
      bottomNavigationBar: selecting
          ? _MultiActionBar(
              count: selectedIds.length,
              locations: locations,
              categories: categories,
            )
          : null,
    );
  }
}

/// 多选模式：底部批量操作条（§4.8 批量删除/移动位置/改分类）。
class _MultiActionBar extends ConsumerWidget {
  final int count;
  final List<StorageLocation> locations;
  final List<Category> categories;

  const _MultiActionBar({
    required this.count,
    required this.locations,
    required this.categories,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: scheme.outline),
        ),
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.start,
          children: [
            Text(count == 0 ? '点选物品加入批量' : '已选 $count 件',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: count == 0
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface)),
            if (count == 0)
              TextButton(
                onPressed: () => _exitSelect(ref),
                child: const Text('取消多选'),
              )
            else
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    onPressed: () => _exitSelect(ref),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    tooltip: '取消多选',
                  ),
                  TextButton(
                    onPressed: () => _move(context, ref),
                    child: const Text('移动位置'),
                  ),
                  TextButton(
                    onPressed: () => _changeCategory(context, ref),
                    child: const Text('改分类'),
                  ),
                  IconButton(
                    onPressed: () => _delete(context, ref),
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 20, color: scheme.error),
                    tooltip: '删除',
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _move(BuildContext context, WidgetRef ref) async {
    final loc = await pickLocationSheet(context, locations);
    if (loc == null) return;
    final ids = ref.read(selectedIdsProvider).toList();
    final actions = ref.read(inventoryActionsProvider);
    for (final id in ids) {
      await actions.moveAllBatches(id, loc.id);
    }
    _exitSelect(ref);
    if (context.mounted) {
      showToast(context, '已移动 ${ids.length} 件到「${loc.name}」');
    }
  }

  Future<void> _changeCategory(BuildContext context, WidgetRef ref) async {
    final cat = await pickCategorySheet(context, categories);
    if (cat == null) return;
    final actions = ref.read(inventoryActionsProvider);
    for (final id in ref.read(selectedIdsProvider)) {
      await actions.changeCategory(id, cat.id);
    }
    _exitSelect(ref);
    if (context.mounted) showToast(context, '已改到「${cat.name}」');
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    // 软删会让本页列表刷新，进异步前缓存 messenger 保证撤销条可见
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: '删除选中的 ${ref.read(selectedIdsProvider).length} 件物品？',
      content: '删除包含其批次与消耗记录，5 秒内可撤销。',
      confirmText: '删除',
      danger: true,
    );
    if (!ok) return;
    final ids = ref.read(selectedIdsProvider).toList();
    final actions = ref.read(inventoryActionsProvider);
    await actions.deleteItems(ids);
    if (context.mounted) _exitSelect(ref);
    showUndoBarOn(messenger, '已移出 ${ids.length} 件物品',
        onUndo: () => actions.undoDeleteItems(ids));
  }

  void _exitSelect(WidgetRef ref) {
    ref.read(selectModeProvider.notifier).state = false;
    ref.read(selectedIdsProvider.notifier).state = {};
  }
}
