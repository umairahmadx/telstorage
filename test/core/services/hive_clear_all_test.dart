/*
 * File: hive_clear_all_test.dart
 * Description: Verifies HiveService.clearAll wipes all account-scoped boxes including transfer queues and resume state.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/hive_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_clear_all_test_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(DownloadJobAdapter());
    }
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(PendingActionAdapter());
    }
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(BackupLedgerEntryAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('clearAll wipes queued transfers and resume state boxes', () async {
    final files = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    final folders = await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    final downloads = await Hive.openBox<DownloadJob>(
      AppConstants.downloadsBox,
    );
    final partitionSync = await Hive.openBox<int>(
      AppConstants.partitionSyncBox,
    );
    final pending = await Hive.openBox<PendingAction>(
      AppConstants.pendingActionsBox,
    );
    final webShares = await Hive.openBox<dynamic>(AppConstants.webSharesBox);
    final uploadChunks = await Hive.openBox<dynamic>(
      AppConstants.uploadChunksBox,
    );
    final backupRules = await Hive.openBox<BackupRule>(
      AppConstants.backupRulesBox,
    );
    final backupLedger = await Hive.openBox<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
    final autoBackupState = await Hive.openBox<bool>(
      AppConstants.autoBackupStateBox,
    );
    final lease = await Hive.openBox<String>(AppConstants.backupRunLeaseBox);

    await files.put(
      'f1',
      FileRecord(
        fileId: 'f1',
        name: 'a.txt',
        metadataMessageId: 1,
        sizeMb: 0.1,
        mimeType: 'text/plain',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      ),
    );
    await folders.put(
      'd1',
      FolderRecord(id: 'd1', name: 'Docs', createdAt: DateTime.now()),
    );
    await downloads.put(
      'f1',
      DownloadJob(
        fileId: 'f1',
        name: 'a.txt',
        mimeType: 'text/plain',
        sizeMb: 0.1,
        addedAt: DateTime.now(),
      ),
    );
    await partitionSync.put('k', 1);
    await pending.put(
      'p1',
      PendingAction(
        id: 'p1',
        actionType: 'deleteFile',
        payload: const {},
        timestamp: DateTime.now(),
      ),
    );
    await webShares.put('f1', {'status': 'queued'});
    await uploadChunks.put('k', 'v');
    await backupRules.put(
      'camera',
      BackupRule(id: 'camera', albumName: 'Camera'),
    );
    await backupLedger.put(
      'a1',
      BackupLedgerEntry(assetId: 'a1', fingerprint: 'fp'),
    );
    await autoBackupState.put('due', true);
    await lease.put('owner', 'workmanager');

    await HiveService.instance.clearAll();

    expect(files, isEmpty);
    expect(folders, isEmpty);
    expect(downloads, isEmpty);
    expect(partitionSync, isEmpty);
    expect(pending, isEmpty);
    expect(webShares, isEmpty);
    expect(uploadChunks, isEmpty);
    expect(backupRules, isEmpty);
    expect(backupLedger, isEmpty);
    expect(autoBackupState, isEmpty);
    expect(lease, isEmpty);
  });
}
