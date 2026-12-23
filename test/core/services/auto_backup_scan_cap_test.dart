/*
 * File: auto_backup_scan_cap_test.dart
 * Description: Regression tests ensuring directory backup scans respect the file cap inside a single directory.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/auto_backup_sources.dart';

void main() {
  test('scanBackupDirectory stops at maxFiles within one directory', () async {
    final tempDir =
        await Directory.systemTemp.createTemp('backup_scan_cap_test_');
    try {
      for (var i = 0; i < 6; i++) {
        await File('${tempDir.path}/file_$i.txt').writeAsString('data$i');
      }
      final rule = BackupRule(
        id: 'docs',
        albumName: 'Docs',
        enabled: true,
        kind: 'directory',
        sourcePath: tempDir.path,
      );

      final result = await scanBackupDirectory(rule, maxFiles: 2);

      expect(result.assets, hasLength(2));
      expect(result.skippedUnresolvable, 0);
    } finally {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  });
}
