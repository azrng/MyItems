import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 通过系统另存为窗口交付已校验的备份。取消返回 null。
Future<String?> saveBackupFile(File source) async {
  final mobile = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final destination = await FilePicker.platform.saveFile(
    dialogTitle: '保存完整备份',
    fileName: p.basename(source.path),
    type: FileType.custom,
    allowedExtensions: ['zip'],
    bytes: mobile ? await source.readAsBytes() : null,
  );
  if (destination == null) return null;
  // 移动端由插件写入，Android 返回的父目录可能与实际选择不同。
  if (mobile) return p.basename(destination);

  // 桌面选择器只返回路径。先在目标目录写完再替换，复制失败时保留原文件。
  final target = File(destination);
  if (await target.exists() &&
      await FileSystemEntity.identical(source.path, target.path)) {
    return destination;
  }
  final staging = await target.parent.createTemp('.warmpantry-');
  try {
    final copy = await source.copy(p.join(staging.path, 'backup.zip'));
    await copy.rename(destination);
  } finally {
    await staging.delete(recursive: true);
  }
  return destination;
}
