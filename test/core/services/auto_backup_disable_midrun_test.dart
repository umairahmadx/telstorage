/*
 * File: auto_backup_disable_midrun_test.dart
 * Description: Regression test ensuring disabling a backup rule mid-run does not mark its backfill complete.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_scheduler.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';

class _StuckUploadBloc extends UploadBloc {
  final List<String> cancelled = [];
  void Function()? onEnqueue;

  @override
  void add(UploadEvent event) {
    if (event is AddUploads) {
      for (final task in event.tasks) {
        TransferQueueService.instance.addTask(TransferTask(
          id: task.id,
          name: task.name,
          type: TransferType.upload,
          sizeMb: (task.size ?? 0) / 1048576,
          addedAt: DateTime.now(),
          status: TransferStatus.uploading,
        ));
      }
      onEnqueue?.call();
      return;
    }
    if (event is CancelUploadTask) {
      cancelled.add(event.taskId);
      TransferQueueService.instance.cancelTask(event.taskId);
    }
  }
}

class _OneFileBackupService extends AutoBackupService {
  _OneFileBackupService({required super.ledgerBox});

  @override
  Future<Result<BackupEligibility>> isEligibleNowManual(
    BackupRule rule, {
    DateTime? now,
  }) async =>
      const Success(BackupEligibility(BackupBlockReason.ready));

  @override
  Future<Result<BackupCollectResult>> collectDueAssets(
    BackupRule rule, {
    int maxItems = AutoBackupService.defaultMaxItems,
    int maxBytes = AutoBackupService.defaultMaxBytes,
    bool includeBackfill = false,
  }) async =>
      const Success(BackupCollectResult(
        plan: BackupPlan(
          uploads: [
            BackupUploadItem(
              asset: BackupAsset(
                assetId: 'asset-1',
                title: 'photo.jpg',
                modifiedMs: 1749000000000,
                sizeBytes: 2048,
                isVideo: false,
              ),
              destinationName: 'photo.jpg',
            ),
          ],
          adoptions: [],
        ),
      ));

  @override
  Future<Result<BackupPath>> ensureBackupPath(
    String albumName, {
    BackupRule? rule,
  }) async =>
      const Success(
        BackupPath(backupFolderId: 'backup-root', albumFolderId: 'album-1'),
      );

  @override
  Future<Result<void>> advanceWatermark({
    required BackupRule rule,
    required List<BackupUploadItem> uploads,
    required Map<String, String> destFileIdsByAssetId,
    String? destFolderId,
    Map<String, String>? destFolderIdsByAssetId,
    bool deleteReplaced = true,
    int skippedKnown = 0,
    int skippedBackfill = 0,
    int skippedCloudAdopted = 0,
    int skippedOversized = 0,
    int skippedType = 0,
    int skippedUnreadable = 0,
    int failedUploads = 0,
    bool planCapped = false,
    BackupPlan? plan,
  }) async =>
      const Success(null);

  @override
  Future<Result<int>> enforceRetention(BackupRule rule) async =>
      const Success(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<BackupRule> rulesBox;
  late Box<BackupLedgerEntry> ledgerBox;
  late Box<bool> stateBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_disable_midrun_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(BackupLedgerEntryAdapter());
    }
    rulesBox = await Hive.openBox<BackupRule>(AppConstants.backupRulesBox);
    ledgerBox = await Hive.openBox<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
    stateBox = await Hive.openBox<bool>(AppConstants.autoBackupStateBox);
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    await rulesBox.close();
    await ledgerBox.close();
    await stateBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('rule disabled mid-run leaves backfill incomplete and retryable',
      () async {
    final rule = BackupRule(
      id: 'camera',
      albumName: 'Camera',
      enabled: true,
      backfillDone: false,
      createdAt: DateTime(2025, 6, 1),
      windowStartMinutes: 0,
      windowEndMinutes: 1440,
    );
    await rulesBox.put('camera', rule);
    final storedRule = rulesBox.get('camera')!;
    final bloc = _StuckUploadBloc();
    bloc.onEnqueue = () {
      storedRule.enabled = false;
    };
    final scheduler = AutoBackupScheduler(
      service: _OneFileBackupService(ledgerBox: ledgerBox),
      rulesBox: rulesBox,
      stateBox: stateBox,
      uploadBloc: bloc,
      registerTask: (_) async {},
      cancelTask: (_) async {},
      resolvePath: (asset) async =>
          (path: '/fake/${asset.title}', isTemporary: false),
      notify: (title, body) async {},
      isUnmetered: () async => true,
      pollInterval: const Duration(milliseconds: 10),
      watchTimeout: const Duration(seconds: 1),
    );

    final outcome =
        await scheduler.consumeDueFlag(manual: true, backfill: true);

    expect(bloc.cancelled, isNotEmpty);
    expect(outcome.backfillComplete, isFalse);
    expect(outcome.needsRetry, isFalse);
    expect(rulesBox.get('camera')!.backfillDone, isFalse);
  });
}
