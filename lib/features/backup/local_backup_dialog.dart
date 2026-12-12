import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/utils/formatters.dart';
import '../../data/services/backup_service.dart';

/// 查看本机已有的 ZIP，可直接另存旧文件或选择一份恢复。
Future<({File file, bool saveCopy})?> selectLocalBackup(
  BuildContext context,
  List<LocalBackup> files,
) {
  return showDialog<({File file, bool saveCopy})>(
    context: context,
    builder: (ctx) => AlertDialog(
      constraints: const BoxConstraints(maxWidth: 560),
      title: const Text('本机备份'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: files.length,
          separatorBuilder: (_, __) => const Divider(),
          itemBuilder: (_, index) {
            final entry = files[index];
            final name = p.basename(entry.file.path);
            final kind = switch (entry.kind) {
              LocalBackupKind.automatic => '自动备份',
              LocalBackupKind.manual => '手动导出',
              LocalBackupKind.preRestore => '恢复前备份',
            };
            final time = entry.modified;
            final seconds = time.second.toString().padLeft(2, '0');
            final theme = Theme.of(ctx).textTheme;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kind, style: theme.titleSmall),
                Text(
                    '${Fmt.date(time)} ${Fmt.time(time)}:$seconds · ${Fmt.bytes(entry.size)}'),
                Tooltip(
                  message: name,
                  excludeFromSemantics: true,
                  child: Text(name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.bodySmall),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(
                          ctx, (file: entry.file, saveCopy: true)),
                      child: const Text('另存为'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(
                          ctx, (file: entry.file, saveCopy: false)),
                      child: const Text('恢复'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
      ],
    ),
  );
}
