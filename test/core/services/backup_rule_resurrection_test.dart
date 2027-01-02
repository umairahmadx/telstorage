/*
 * File: backup_rule_resurrection_test.dart
 * Description: Regression test ensuring backup runs do not recreate a backup
 * source that was removed while the run was in flight.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<BackupRule> rulesBox;
  late Box<BackupLedgerEntry> ledgerBox;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('backup_rule_resurrection_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(BackupLedgerEntryAdapter());
    }
    await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    await Hive.openBox<int>(AppConstants.partitionSyncBox);
    rulesBox = await Hive.openBox<BackupRule>(AppConstants.backupRulesBox);
    ledgerBox = await Hive.openBox<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('advanceWatermark does not recreate a rule deleted mid-run', () async {
    final rule = BackupRule(
      id: 'camera',
      albumName: 'Camera',
      enabled: true,
      backfillDone: true,
      createdAt: DateTime(2025, 6, 1),
    );
    await rulesBox.put(rule.id, rule);
    await rulesBox.delete(rule.id);
    expect(rulesBox.containsKey(rule.id), isFalse);

    final service = AutoBackupService(ledgerBox: ledgerBox);
    final result = await service.advanceWatermark(
      rule: rule,
      uploads: const [],
      destFileIdsByAssetId: const {},
    );

    expect(result.isSuccess, isTrue);
    expect(
      rulesBox.containsKey(rule.id),
      isFalse,
      reason: 'A removed backup source must not be resurrected by run stats',
    );
  });
}
