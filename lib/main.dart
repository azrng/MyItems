import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'data/database/app_database.dart';
import 'data/repositories/inventory_repository.dart';
import 'providers/core_providers.dart';
import 'providers/settings_provider.dart';
import 'widgets/friendly_error_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 构建期异常显示品牌化视图（release 不暴露技术细节，debug 附堆栈，长按可复制）
  ErrorWidget.builder = (details) => FriendlyErrorView(details: details);
  final dirs = await resolveAppDirectories();
  final db = openAppDatabase(dirs.db);
  await db.restoreCorrectedItems();

  // 启动期读取设置快照，供首帧（主题/引导路由）同步使用
  final raw = await DriftInventoryRepository(db).getAllSettings();
  final seed = settingsFromMap(raw);

  runApp(ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      imageDirProvider.overrideWithValue(dirs.images),
      backupDirsProvider.overrideWithValue((
        backup: dirs.backup,
        export: dirs.export,
        cache: dirs.cache,
        db: dirs.db,
      )),
      settingsSeedProvider.overrideWithValue(seed),
    ],
    child: const WarmPantryApp(),
  ));
}
