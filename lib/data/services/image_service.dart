import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/utils/formatters.dart';

/// 物品图片生命周期（requirement.md §4.10）。
/// 压缩由 image_picker(maxWidth/maxHeight/imageQuality) 在采集时完成；
/// 这里负责新文件入库和无引用图片清理。
class ImageService {
  final Directory imagesDir;
  ImageService(this.imagesDir);

  Future<void> ensureDir() async {
    if (!await imagesDir.exists()) await imagesDir.create(recursive: true);
  }

  /// 把采集到的临时文件收编为受管文件名，返回文件名（不含路径）。
  Future<String?> importPicked(String? pickedPath) async {
    if (pickedPath == null) return null;
    await ensureDir();
    final name = '${newId()}${p.extension(pickedPath)}';
    final target = File(p.join(imagesDir.path, name));
    await target.create(exclusive: true);
    try {
      await File(pickedPath).copy(target.path);
      return name;
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  File? resolve(String? name) {
    // 备份中的图片引用只允许文件名，不能解析到应用图片目录外。
    if (name == null ||
        name.isEmpty ||
        name == '.' ||
        name == '..' ||
        p.windows.basename(name) != name ||
        p.windows.rootPrefix(name).isNotEmpty ||
        p.posix.basename(name) != name) {
      return null;
    }
    return File(p.join(imagesDir.path, name));
  }

  /// 清理批次和录入草稿均未引用的图片。
  Future<int> removeOrphans(Set<String> referencedNames) async {
    if (!await imagesDir.exists()) return 0;
    var removed = 0;
    await for (final f in imagesDir.list()) {
      if (f is! File) continue;
      if (!referencedNames.contains(p.basename(f.path))) {
        await f.delete();
        removed++;
      }
    }
    return removed;
  }

  Future<int> dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is File) total += await f.length();
    }
    return total;
  }

  Future<int> imagesBytes() => dirSize(imagesDir);
}
