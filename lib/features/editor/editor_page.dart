import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/haptics.dart';
import '../../data/database/app_database.dart';
import '../../providers/actions.dart';
import '../../providers/core_providers.dart';
import '../../providers/inventory_providers.dart';
import '../../providers/settings_provider.dart';
import '../../core/utils/result.dart';
import '../../widgets/common.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/expiry_date_picker.dart';
import 'location_quick_sheet.dart';
import 'unit_picker_sheet.dart';

/// 添加 / 编辑物品（requirement.md §5.6、§4.6；编辑复用表单 §4.7）。
class EditorPage extends ConsumerStatefulWidget {
  final String? editItemId;
  final String? editBatchId;

  const EditorPage({super.key, this.editItemId, this.editBatchId});

  @override
  ConsumerState<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends ConsumerState<EditorPage> {
  final _form = GlobalKey<FormState>();
  final _categoryKey = GlobalKey();
  final _locationKey = GlobalKey();
  final _scroll = ScrollController();
  final _name = TextEditingController();
  final _spec = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _price = TextEditingController();
  final _notes = TextEditingController();

  String? _categoryId;
  String? _locationId;
  String _unit = '袋';
  bool _isConsumable = true;
  bool _reminderEnabled = true;
  DateTime? _expiry;
  DateTime? _purchaseDate;
  String? _pickedImage;
  String? _editingBatchId;
  String? _draftPhotoName;
  String? _loadedDraft;
  bool _savingDraft = false;
  bool _initialized = false;
  bool _submitting = false; // 提交防重：保存进行中禁用按钮并拦截重复提交
  late String _pristine; // 初始化完成时的字段快照，作为返回脏检查基线

  bool get _editing => widget.editItemId != null;

  @override
  void dispose() {
    _scroll.dispose();
    for (final controller in [_name, _spec, _qty, _price, _notes]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// 主批次 = 最新入库批次（与详情页批次列表排序一致，避免编辑落到最旧批次）。
  Batch? _primaryOf(List<Batch> batches) {
    if (batches.isEmpty) return null;
    final sorted = [...batches]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return sorted.first;
  }

  /// 表单字段快照：返回时与 [_pristine] 对比判断是否有未保存修改。
  String _snapshot() => [
        _name.text,
        _spec.text,
        _qty.text,
        _price.text,
        _notes.text,
        _categoryId,
        _locationId,
        _unit,
        _isConsumable,
        _reminderEnabled,
        _expiry?.toIso8601String(),
        _purchaseDate?.toIso8601String(),
        _pickedImageTempPath,
        _pickedImage,
        _draftPhotoName,
      ].join('\u241F');

  bool get _dirty => _initialized && _snapshot() != _pristine;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    if (_editing) {
      final item = await ref
          .read(inventoryRepositoryProvider)
          .getItem(widget.editItemId!);
      if (!mounted) return;
      if (item == null) {
        if (mounted) Navigator.pop(context);
        return;
      }
      final batches = await ref
          .read(inventoryRepositoryProvider)
          .getBatchesOfItems([item.id]);
      if (!mounted) return;
      final primary = widget.editBatchId == null
          ? _primaryOf(batches)
          : batches.where((b) => b.id == widget.editBatchId).firstOrNull;
      if (widget.editBatchId != null && primary == null) {
        showToast(context, '原批次已不存在，请重新打开物品');
        context.pop();
        return;
      }
      _editingBatchId = primary?.id;
      _name.text = item.name;
      _spec.text = item.spec ?? '';
      _categoryId = item.categoryId;
      _locationId = primary?.locationId ?? item.lastLocationId;
      _unit = primary?.unit ?? '袋';
      _isConsumable = item.isConsumable;
      _reminderEnabled = item.reminderEnabled;
      _expiry = primary?.expiryDate;
      _purchaseDate = primary?.purchaseDate;
      _price.text =
          primary?.purchasePrice == null ? '' : '${primary!.purchasePrice}';
      _notes.text = primary?.notes ?? '';
      _pickedImage = primary?.imagePath;
    } else {
      // 默认带出上次使用的单位与位置（§4.6）
      final settings = ref.read(settingsProvider);
      if (settings.lastUsedUnit != null) _unit = settings.lastUsedUnit!;
      final items = ref.read(itemsProvider).value ?? const <Item>[];
      if (items.isNotEmpty) _locationId = items.first.lastLocationId;

      // 「再买一次」预填：extra 携带归档物品 id（§4.4）
      final extra = GoRouterState.of(context).extra;
      if (extra is String) {
        final item = await ref.read(inventoryRepositoryProvider).getItem(extra);
        if (!mounted) return;
        if (item != null) {
          final batches = await ref
              .read(inventoryRepositoryProvider)
              .getBatchesOfItems([item.id]);
          if (!mounted) return;
          final last = _primaryOf(batches);
          _name.text = item.name;
          _spec.text = item.spec ?? '';
          _categoryId = item.categoryId;
          _locationId = last?.locationId ?? item.lastLocationId;
          _unit = last?.unit ?? _unit;
          _isConsumable = item.isConsumable;
          _qty.text = Fmt.exactQuantity(last?.initialQuantity ?? 1);
        }
      } else {
        await _restoreDraft();
      }
    }
    _pristine = _snapshot();
    if (mounted) setState(() => _initialized = true);
  }

  Future<void> _restoreDraft() async {
    final raw = await ref
        .read(inventoryRepositoryProvider)
        .getSetting(SettingKeys.draft);
    if (!mounted || raw == null || raw.isEmpty) return;
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      _name.text = d['name'] ?? '';
      _spec.text = d['spec'] ?? '';
      _qty.text = '${d['qty'] ?? 1}';
      _categoryId = d['categoryId'];
      _locationId = d['locationId'];
      _unit = d['unit'] ?? _unit;
      _isConsumable = d['isConsumable'] ?? true;
      _expiry = d['expiry'] == null ? null : DateTime.tryParse(d['expiry']);
      _price.text = d['price'] ?? '';
      _notes.text = d['notes'] ?? '';
      _purchaseDate = DateTime.tryParse(d['purchaseDate'] ?? '');
      _reminderEnabled = d['reminderEnabled'] ?? true;
      _loadedDraft = raw;
      final imageName = d['imageName'] as String?;
      if (imageName != null) {
        final photo = ref.read(imageServiceProvider).resolve(imageName);
        if (photo != null && await photo.exists()) {
          _draftPhotoName = imageName;
        } else if (mounted) {
          showToast(context, '草稿照片已失效，请重新选择');
        }
      }
    } catch (_) {
      // 草稿损坏时直接忽略，不阻断录入
    }
  }

  Future<void> _saveDraft() async {
    if (!_initialized || _savingDraft || _submitting) return;
    final repo = ref.read(inventoryRepositoryProvider);
    final picked = _pickedImageTempPath;
    final images = picked == null ? null : ref.read(imageServiceProvider);
    final before = _snapshot();
    final fields = <String, Object?>{
      'name': _name.text,
      'spec': _spec.text,
      'qty': _qty.text,
      'categoryId': _categoryId,
      'locationId': _locationId,
      'unit': _unit,
      'isConsumable': _isConsumable,
      'expiry': _expiry?.toIso8601String(),
      'price': _price.text,
      'notes': _notes.text,
      'purchaseDate': _purchaseDate?.toIso8601String(),
      'reminderEnabled': _reminderEnabled,
      'savedAt': DateTime.now().toIso8601String(),
    };
    setState(() => _savingDraft = true);
    try {
      final saved = await repo.transaction(() async {
        fields['imageName'] = picked == null
            ? _draftPhotoName
            : await images!.importPicked(picked);
        final raw = jsonEncode(fields);
        await repo.setSetting(SettingKeys.draft, raw);
        return raw;
      });
      _loadedDraft = saved;
      if (!mounted) return;
      final unchanged = before == _snapshot();
      if (_pickedImageTempPath == picked) {
        _draftPhotoName = fields['imageName'] as String?;
        _pickedImageTempPath = null;
      }
      if (unchanged) _pristine = _snapshot();
      showToast(context, '草稿已保存，下次进入自动恢复');
    } catch (_) {
      if (mounted) showToast(context, '草稿保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingDraft = false);
    }
  }

  /// 提交防重外壳：保存进行中忽略重复点击，按钮由 [_submitting] 禁用。
  Future<void> _submit({required bool continueNext}) async {
    if (_submitting || _savingDraft || !_initialized) return;
    _submitting = true;
    if (mounted) setState(() {});
    try {
      await _doSubmit(continueNext: continueNext);
    } finally {
      _submitting = false;
      if (mounted) setState(() {});
    }
  }

  void _reveal(BuildContext field) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (field.mounted) {
        Scrollable.ensureVisible(field, alignment: 0.25);
      }
    });
  }

  Future<void> _doSubmit({required bool continueNext}) async {
    FocusScope.of(context).unfocus();
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      _reveal(invalid.first.context);
      return;
    }
    if (_categoryId == null) {
      _reveal(_categoryKey.currentContext!);
      Haptics.warning();
      showToast(context, '请选择分类');
      return;
    }
    if (_locationId == null) {
      _reveal(_locationKey.currentContext!);
      Haptics.warning();
      showToast(context, '请选择存放位置');
      return;
    }
    final qty = double.tryParse(_qty.text) ?? 0;

    final actions = ref.read(inventoryActionsProvider);
    final price = double.tryParse(_price.text);

    if (_editing) {
      final batchId = _editingBatchId;
      if (batchId == null) {
        if (mounted) showToast(context, '批次缺失，无法保存');
        return;
      }
      final result = await actions.saveEdits(
        itemId: widget.editItemId!,
        batchId: batchId,
        batchOnly: widget.editBatchId != null,
        name: _name.text,
        spec: _spec.text.isEmpty ? null : _spec.text,
        categoryId: _categoryId!,
        icon: _categoryIcon,
        isConsumable: _isConsumable,
        reminderEnabled: _reminderEnabled,
        locationId: _locationId,
        expiryDate: _expiry,
        purchasePrice: price,
        purchaseDate: _purchaseDate,
        notes: _notes.text.isEmpty ? null : _notes.text,
        pickedImagePath: _pickedImageTempPath,
      );
      if (result is Success<void>) {
        if (mounted) {
          Haptics.success();
          showToast(context, '已保存');
        }
        if (mounted) context.pop();
      } else if (result is Failure<void> && mounted) {
        showToast(context, result.message);
      }
      return;
    }

    String? existingId;
    final same = await actions.findSameName(_name.text);
    if (!mounted) return;
    if (same.isNotEmpty) {
      final choice = await _askSameName(same);
      if (!mounted || choice == null) return;
      existingId = choice.id;
    }

    final repo = ref.read(inventoryRepositoryProvider);
    final savedPhoto = _draftPhotoName == null
        ? null
        : ref.read(imageServiceProvider).resolve(_draftPhotoName)?.path;
    final result = await actions.saveIntake(
      existingItemId: existingId,
      name: _name.text,
      spec: _spec.text.isEmpty ? null : _spec.text,
      categoryId: _categoryId!,
      icon: _categoryIcon,
      isConsumable: _isConsumable,
      reminderEnabled: _reminderEnabled,
      locationId: _locationId!,
      quantity: qty,
      unit: _unit,
      expiryDate: _expiry,
      purchasePrice: price,
      purchaseDate: _purchaseDate,
      notes: _notes.text.isEmpty ? null : _notes.text,
      pickedImagePath: _pickedImageTempPath ?? savedPhoto,
      source: LogSources.manual, // 添加页挂批次是手动录入，不是快捷再入库
    );
    if (result is Success<Item>) {
      // 只消费本表单恢复或明确保存过的草稿，保留其他录入或回购窗口的草稿。
      var message = '已入库 🧾';
      final loaded = _loadedDraft;
      if (loaded != null) {
        try {
          await repo.transaction(() async {
            if (await repo.getSetting(SettingKeys.draft) == loaded) {
              await repo.setSetting(SettingKeys.draft, '');
            }
          });
        } catch (_) {
          message = '已入库，旧草稿未能清除';
        }
      }
      if (!mounted) return;
      Haptics.success();
      showToast(context, message);
      if (continueNext) {
        _resetForNext();
      } else {
        context.pop();
      }
    } else if (result is Failure<Item> && mounted) {
      showToast(context, result.message);
    }
  }

  String? get _categoryIcon {
    final cats = ref.read(categoriesProvider).value ?? const <Category>[];
    return cats.where((c) => c.id == _categoryId).firstOrNull?.icon;
  }

  /// 日历日差（同日为 0），避免带时刻相减导致快捷选中态漂移。
  int _daysFromToday(DateTime d) {
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
  }

  /// 同名检查（§4.6）：挂到已有物品作为新批次，或确认为新物品。
  Future<({String? id})?> _askSameName(List<Item> matches) {
    final scheme = Theme.of(context).colorScheme;
    final views = {
      for (final v in ref.read(libraryViewsProvider)) v.item.id: v
    };
    final locations = {
      for (final l
          in ref.read(locationsProvider).value ?? const <StorageLocation>[])
        l.id: l.name,
    };
    String description(Item item) {
      final view = views[item.id];
      final location =
          locations[view?.primaryBatch?.locationId ?? item.lastLocationId];
      return [
        if (view?.category != null) view!.category!.name,
        if (location != null) location,
        if (view != null) view.remainingLabel,
        '${Fmt.date(item.createdAt)} ${Fmt.time(item.createdAt)}',
      ].join(' · ');
    }

    FocusManager.instance.primaryFocus?.unfocus();
    return showDialog<({String? id})>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('已有同名物品',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (matches.length > 1) const Text('选择要添加批次的物品'),
            for (final item in matches)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                    '${item.name} · ${item.spec?.isNotEmpty == true ? item.spec : "无规格"}'),
                subtitle: Text(description(item)),
                trailing:
                    matches.length > 1 ? const Icon(Icons.chevron_right) : null,
                onTap: matches.length > 1
                    ? () => Navigator.pop(ctx, (id: item.id,))
                    : null,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, (id: null,)),
            child: const Text('作为新物品'),
          ),
          if (matches.length == 1)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, (id: matches.single.id,)),
              child: const Text('挂到它名下'),
            ),
        ],
      ),
    );
  }

  void _resetForNext() {
    _form.currentState?.reset();
    _scroll.jumpTo(0);
    _name.clear();
    _spec.clear();
    _qty.text = '1';
    _price.clear();
    _notes.clear();
    _expiry = null;
    _purchaseDate = null;
    // 照片属单件私有，不随连续录入带入下一件
    _pickedImageTempPath = null;
    _draftPhotoName = null;
    _loadedDraft = null;
    _pristine = _snapshot(); // 重置后以清空态为脏检查基线
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final availableHeight =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compactKeyboard =
        media.viewInsets.bottom > 0 && availableHeight < 340;
    final scheme = Theme.of(context).colorScheme;
    final c = Theme.of(context).extension<AppColors>()!;
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final locations =
        ref.watch(locationsProvider).value ?? const <StorageLocation>[];
    final templateDays = _categoryId == null
        ? null
        : ref.watch(expiryTemplateByCategoryProvider)[_categoryId];

    return PopScope(
      // canPop 恒 false：返回一律先进脏检查，未保存修改时二次确认防误滑丢弃
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _submitting || _savingDraft) return;
        // await 前先取 router：避免把 BuildContext 带过 async gap
        final router = GoRouter.of(context);
        if (_dirty) {
          final ok = await confirmDialog(
            context,
            title: _editing ? '放弃本次修改？' : '放弃录入内容？',
            content: '当前内容尚未保存，离开后将丢失。',
            confirmText: '放弃修改',
            danger: true,
          );
          if (!ok || !mounted) return;
        }
        router.pop();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    const AppBackButton(),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                          widget.editBatchId != null
                              ? '编辑批次'
                              : (_editing ? '编辑物品' : '添加物品'),
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w900)),
                    ),
                    if (!_editing)
                      TextButton(
                        onPressed: !_initialized || _savingDraft || _submitting
                            ? null
                            : _saveDraft,
                        child: const Text('存草稿'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: !_initialized
                    ? const Center(child: CircularProgressIndicator())
                    : Form(
                        key: _form,
                        // 主按钮固定底部（design-system form_rules.submit_position）：
                        // 批量录入时保存键始终处于拇指热区，不必滚动到表单末尾
                        child: Column(
                          children: [
                            Expanded(
                              // 保持各字段注册在 Form 中，滚出视口后也参与校验。
                              child: SingleChildScrollView(
                                controller: _scroll,
                                padding: const EdgeInsets.fromLTRB(
                                    AppTheme.pagePadding,
                                    8,
                                    AppTheme.pagePadding,
                                    8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _photoPicker(scheme, c),
                                    if (widget.editBatchId != null)
                                      _fieldLabel([
                                        _name.text,
                                        if (_spec.text.isNotEmpty) _spec.text
                                      ].join(' · '))
                                    else ...[
                                      _fieldLabel('物品名称', required: true),
                                      TextFormField(
                                        controller: _name,
                                        validator: (v) =>
                                            (v == null || v.trim().isEmpty)
                                                ? '名称不能为空'
                                                : null,
                                      ),
                                      _fieldLabel('规格（包装描述，选填）'),
                                      TextFormField(
                                        controller: _spec,
                                        decoration: const InputDecoration(
                                            hintText:
                                                '如 250ml×12 / 500g / 20片'),
                                      ),
                                      _fieldLabel('物品分类', required: true),
                                      KeyedSubtree(
                                          key: _categoryKey,
                                          child: _categoryGrid(
                                              categories, c, scheme)),
                                    ],
                                    _fieldLabel('存放位置', required: true),
                                    KeyedSubtree(
                                        key: _locationKey,
                                        child: _locationGrid(
                                            locations, c, scheme)),
                                    if (!_editing) ...[
                                      _fieldLabel('数量与计量单位', required: true),
                                      _quantityRow(c, scheme),
                                    ] else ...[
                                      _fieldLabel('余量'),
                                      Text('编辑不直接改数量；请到物品详情页用「校正」调整余量',
                                          style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: c.inkFaint)),
                                    ],
                                    _fieldLabel('到期日期（快捷选项按分类记忆）'),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: OutlinedButton(
                                            onPressed: () async {
                                              final d =
                                                  await showExpiryDatePicker(
                                                context,
                                                selectedDate: _expiry,
                                              );
                                              if (mounted && d != null) {
                                                setState(() => _expiry = d);
                                              }
                                            },
                                            child: Text(_expiry == null
                                                ? '选择日期（可留空 = 无期限）'
                                                : Fmt.date(_expiry!)),
                                          ),
                                        ),
                                        if (_expiry != null)
                                          IconButton(
                                            onPressed: () =>
                                                setState(() => _expiry = null),
                                            icon: const Icon(
                                                Icons.close_rounded,
                                                size: 18),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final d in [3, 7, 30, 90, 180])
                                          ChoiceChip(
                                            label: Text(_quickLabel(d)),
                                            selected: _expiry != null &&
                                                _daysFromToday(_expiry!) == d,
                                            onSelected: (_) => setState(() {
                                              _expiry = DateTime.now()
                                                  .add(Duration(days: d));
                                            }),
                                          ),
                                        if (templateDays != null)
                                          InputChip(
                                            label: Text('上次同类：$templateDays 天'),
                                            onPressed: () => setState(() {
                                              _expiry = DateTime.now().add(
                                                  Duration(days: templateDays));
                                            }),
                                          ),
                                      ],
                                    ),
                                    if (!_editing) ...[
                                      _fieldLabel('单价与购买日期（仅记录，不做统计）'),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextFormField(
                                              controller: _price,
                                              validator: (text) {
                                                if (text == null ||
                                                    text.trim().isEmpty) {
                                                  return null;
                                                }
                                                final price =
                                                    double.tryParse(text);
                                                if (price == null ||
                                                    !price.isFinite ||
                                                    price < 0) {
                                                  return '请输入有效的非负单价';
                                                }
                                                return null;
                                              },
                                              keyboardType: const TextInputType
                                                  .numberWithOptions(
                                                  decimal: true),
                                              decoration: const InputDecoration(
                                                  hintText: '¥ 选填',
                                                  errorMaxLines: 3),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: OutlinedButton(
                                              onPressed: () async {
                                                FocusManager
                                                    .instance.primaryFocus
                                                    ?.unfocus();
                                                final d = await showDatePicker(
                                                  context: context,
                                                  initialDate: DateTime.now(),
                                                  firstDate: DateTime(2020),
                                                  lastDate: DateTime.now().add(
                                                      const Duration(
                                                          days: 365)),
                                                );
                                                if (d != null) {
                                                  setState(
                                                      () => _purchaseDate = d);
                                                }
                                              },
                                              child: Text(_purchaseDate == null
                                                  ? '购买日期 选填'
                                                  : Fmt.date(_purchaseDate!)),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      SwitchRow(
                                        title: '计为耗材',
                                        subtitle: '关闭后为耐用品：不参与余量消耗与用量提醒',
                                        value: _isConsumable,
                                        onChanged: (v) =>
                                            setState(() => _isConsumable = v),
                                      ),
                                      const SizedBox(height: 10),
                                      SwitchRow(
                                        title: '临期提醒',
                                        subtitle: '到期前按预警天数聚合提醒（默认开）',
                                        value: _reminderEnabled,
                                        onChanged: (v) => setState(
                                            () => _reminderEnabled = v),
                                      ),
                                    ],
                                    _fieldLabel('备注'),
                                    TextFormField(
                                      controller: _notes,
                                      maxLines: 2,
                                      decoration: const InputDecoration(
                                          hintText: '如 已开封，开封后 4 天内吃完'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            // 极短视口优先显示输入内容，收起键盘后恢复固定提交区。
                            if (!compactKeyboard)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                    AppTheme.pagePadding,
                                    8,
                                    AppTheme.pagePadding,
                                    8),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FilledButton(
                                      onPressed: _submitting || _savingDraft
                                          ? null
                                          : () => _submit(continueNext: false),
                                      child: _submitting
                                          ? const SizedBox(
                                              height: 18,
                                              width: 18,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2))
                                          : Text(_editing ? '保存' : '加入库存'),
                                    ),
                                    if (!_editing) ...[
                                      const SizedBox(height: 8),
                                      OutlinedButton(
                                        onPressed: _submitting || _savingDraft
                                            ? null
                                            : () => _submit(continueNext: true),
                                        child: const Text('保存并继续录入下一件'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _quickLabel(int d) => d == 3
      ? '3 天'
      : d == 7
          ? '7 天'
          : d == 30
              ? '1 个月'
              : d == 90
                  ? '3 个月'
                  : '6 个月';

  Widget _fieldLabel(String text, {bool required = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 16, 0, 7),
      child: Row(
        children: [
          Flexible(
            child: Text(text,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          ),
          if (required)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Text('*',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: scheme.onPrimaryContainer)),
            ),
        ],
      ),
    );
  }

  String? _pickedImageTempPath;
  bool _pickingImage = false; // 选图防重入：并发调用会让 image_picker 挂起、入口失灵

  /// 显式二选一（拍照 / 从相册选择），不做自动 fallback：
  /// 自动续弹相册会在用户取消相机后意外打开选择器，且链条异常时拍照入口会卡死。
  Future<void> _pickImage() async {
    if (_pickingImage) return;
    if (mounted) setState(() => _pickingImage = true);
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final source = await showAppSheet<ImageSource>(
        context,
        child: AppBottomSheet(
          title: '添加物品照片',
          body: Column(
            children: [
              ListTile(
                leading: const Text('📷', style: TextStyle(fontSize: 18)),
                title: const Text('拍照',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              ListTile(
                leading: const Text('🖼️', style: TextStyle(fontSize: 18)),
                title: const Text('从相册选择',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
      if (source == null) return;
      final x = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 80,
      );
      if (x != null && mounted) {
        setState(() => _pickedImageTempPath = x.path);
      }
    } catch (e) {
      // 权限被拒等环境失败：明确反馈而不是让入口静默失灵
      debugPrint('pickImage failed: $e');
      if (mounted) showToast(context, '打开相机或相册失败，请检查相关权限');
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Widget _photoPicker(ColorScheme scheme, AppColors c) {
    return InkWell(
      onTap: _pickImage,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: scheme.outlineVariant,
              strokeAlign: BorderSide.strokeAlignInside),
        ),
        child: _pickedImageTempPath == null && _draftPhotoName == null && _pickedImage == null
            ? Text('📷 拍照记录物品外观（选填）',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.inkFaint))
            : const Text('已选择照片（保存时入库）✓',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _categoryGrid(
      List<Category> categories, AppColors c, ColorScheme scheme) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final cat in categories)
          InkWell(
            onTap: () => setState(() {
              _categoryId = cat.id;
              // 分类切换时按分类记忆预填效期（模板 chips 在下方提供）
            }),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: _categoryId == cat.id
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: _categoryId == cat.id
                        ? scheme.primary
                        : scheme.outline),
              ),
              child: Text('${cat.icon ?? ''} ${cat.name}',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _categoryId == cat.id
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface)),
            ),
          ),
      ],
    );
  }

  Widget _locationGrid(
      List<StorageLocation> locations, AppColors c, ColorScheme scheme) {
    final active = locations.where((l) => l.isActive).toList();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final l in active)
          InkWell(
            onTap: () => setState(() => _locationId = l.id),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: _locationId == l.id
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color:
                        _locationId == l.id ? scheme.primary : scheme.outline),
              ),
              child: Text('${l.icon ?? '📍'} ${l.name}',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _locationId == l.id
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface)),
            ),
          ),
        InkWell(
          onTap: () async {
            final created = await showLocationQuickSheet(context);
            if (created != null) setState(() => _locationId = created);
          },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: scheme.outline, style: BorderStyle.solid),
            ),
            child: Text('➕ 新增位置',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: c.inkFaint)),
          ),
        ),
      ],
    );
  }

  Widget _quantityRow(AppColors c, ColorScheme scheme) {
    return Row(
      children: [
        _roundBtn(Icons.remove_rounded, () {
          final v = (double.tryParse(_qty.text) ?? 1) - 1;
          if (v.isFinite && v >= 1) setState(() => _qty.text = Fmt.exactQuantity(v));
        }, scheme),
        const SizedBox(width: 12),
        SizedBox(
          width: 64,
          child: TextFormField(
            controller: _qty,
            textAlign: TextAlign.center,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) {
              final qty = double.tryParse(v ?? '');
              return qty == null || !qty.isFinite || qty <= 0 ? '>0' : null;
            },
          ),
        ),
        const SizedBox(width: 12),
        _roundBtn(Icons.add_rounded, () {
          final v = (double.tryParse(_qty.text) ?? 0) + 1;
          if (v.isFinite) setState(() => _qty.text = Fmt.exactQuantity(v));
        }, scheme),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: () async {
              final unit = await showUnitPickerSheet(context, current: _unit);
              if (unit != null && unit.isNotEmpty) {
                setState(() => _unit = unit);
              }
            },
            child: InputDecorator(
              decoration: const InputDecoration(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_unit,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w800)),
                  ),
                  Icon(Icons.expand_more_rounded, size: 16, color: c.inkFaint),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _roundBtn(IconData icon, VoidCallback onTap, ColorScheme scheme) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 40,
        height: 44,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, size: 18, color: scheme.onSurfaceVariant),
      ),
    );
  }
}
