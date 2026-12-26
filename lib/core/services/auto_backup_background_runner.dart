/*
 * File: auto_backup_background_runner.dart
 * Description: Android background-isolate auto-backup execution using the
 * WorkManager foreground-worker pipeline.
 */

import 'dart:io';

import 'package:hive/hive.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/backup_run_lease.dart';
import 'package:telstorage/core/services/error_log_service.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/metadata_sync_coordinator.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/core/utils/secure_storage.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';

/// Executes a scheduled backup without the UI isolate or UploadBloc.
class AutoBackupBackgroundRunner {
  /// Service that scans media, resolves folders, and persists the ledger.
  final AutoBackupService _backup;

  /// Upload pipeline rebuilt inside the background isolate.
  final UploadService _uploads;

  /// Backup rules persisted for the logged-in account.
  final Box<BackupRule> _rules;

  /// Shared due-state box used by the foreground and background workers.
  final Box<bool> _state;

  /// Resolves a device asset into an uploadable path.
  final BackupPathResolver _resolvePath;

  /// Constructs an injectable background runner.
  AutoBackupBackgroundRunner({
    required AutoBackupService backup,
    required UploadService uploads,
    required Box<BackupRule> rules,
    required Box<bool> state,
    BackupPathResolver? resolvePath,
  })  : _backup = backup,
        _uploads = uploads,
        _rules = rules,
        _state = state,
        _resolvePath = resolvePath ?? _resolveAssetPath;

  /// Builds production dependencies and runs one scheduled background pass.
  static Future<BackupRunOutcome> runProduction({
    DateTime? now,
    Future<String?> Function(String key)? readCredential,
  }) async {
    final read = readCredential ?? SecureStorage.instance.read;
    final token = await read(AppConstants.keyBotToken);
    final channelId = await read(AppConstants.keyChannelId);
    if (token == null || channelId == null) {
      return const BackupRunOutcome(
        status: BackupRunStatus.failed,
        label: 'Background backup credentials unavailable',
      );
    }

    await _openBackgroundBoxes();
    await ErrorLogService.instance.init();

    final telegram = TelegramService();
    await telegram.init(token, channelId);
    final hive = HiveService.instance;
    final metadata = MetadataService(telegram);
    final coordinator = MetadataSyncCoordinator(
      metadata,
      metadata.partitionService,
    );
    final files = FileManagerService(metadata, telegram, hive, coordinator);
    final backup = AutoBackupService(
      hive: hive,
      fileManager: files,
      isUnmetered: Connectivity.isUnmetered,
    );
    final uploads = UploadService(telegram, metadata, hive);
    final rules = Hive.box<BackupRule>(AppConstants.backupRulesBox);
    final state = Hive.box<bool>(AppConstants.autoBackupStateBox);

    return AutoBackupBackgroundRunner(
      backup: backup,
      uploads: uploads,
      rules: rules,
      state: state,
    ).run(now: now);
  }

  /// Opens every local box required by the background upload pipeline.
  static Future<void> _openBackgroundBoxes() async {
    await HiveService.openBoxDefensively<FileRecord>(AppConstants.filesBox);
    await HiveService.openBoxDefensively<FolderRecord>(AppConstants.foldersBox);
    await HiveService.openBoxDefensively<DownloadJob>(
      AppConstants.downloadsBox,
    );
    await HiveService.openBoxDefensively<PendingAction>(
      AppConstants.pendingActionsBox,
      preserveQuarantine: true,
    );
    await HiveService.openBoxDefensively(AppConstants.webSharesBox);
    await HiveService.openBoxDefensively(AppConstants.uploadChunksBox);
    await HiveService.openBoxDefensively<int>(AppConstants.partitionSyncBox);
    await HiveService.openBoxDefensively<BackupRule>(
      AppConstants.backupRulesBox,
    );
    await HiveService.openBoxDefensively<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
    await HiveService.openBoxDefensively<bool>(AppConstants.autoBackupStateBox);
    await HiveService.openBoxDefensively<String>(
      AppConstants.backupRunLeaseBox,
    );
    await HiveService.openBoxDefensively(AppConstants.errorLogsBox);
  }

  /// Runs one due scheduled pass and leaves the due flag armed on failure.
  Future<BackupRunOutcome> run({DateTime? now}) async {
    final at = now ?? DateTime.now();
    final due =
        _state.get(AppConstants.autoBackupDueKey, defaultValue: false) ?? false;
    if (!due) {
      return const BackupRunOutcome(
        status: BackupRunStatus.notDue,
        label: 'Not due',
      );
    }

    // F6: do not run while the app is already backing up. Leave the due flag
    // armed so the app (or the next worker) performs the pass.
    final lease = _runLease;
    if (lease != null && !await lease.claim(backgroundRunOwner, at)) {
      return const BackupRunOutcome(
        status: BackupRunStatus.ineligible,
        label: 'A backup is already running in the app',
      );
    }
    try {
      final rules = _rules.values.where((rule) => rule.enabled).toList();
      if (rules.isEmpty) {
        return const BackupRunOutcome(
          status: BackupRunStatus.noRule,
          label: 'Off',
        );
      }

      final outcomes = <BackupRunOutcome>[];
      for (final rule in rules) {
        outcomes.add(await _runRule(rule, now: now));
      }
      final merged = _mergeOutcomes(outcomes);
      if (merged.status == BackupRunStatus.ran && !merged.needsRetry) {
        await _state.put(AppConstants.autoBackupDueKey, false);
      }
      return merged;
    } finally {
      await lease?.release(backgroundRunOwner);
    }
  }

  /// Cross-isolate run lease (F6), or null when the box is not open.
  BackupRunLease? get _runLease {
    try {
      return Hive.isBoxOpen(AppConstants.backupRunLeaseBox)
          ? BackupRunLease(Hive.box<String>(AppConstants.backupRunLeaseBox))
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Combines per-rule outcomes; a single rule keeps its exact outcome.
  static BackupRunOutcome _mergeOutcomes(List<BackupRunOutcome> outcomes) {
    if (outcomes.length == 1) return outcomes.first;
    var photos = 0;
    var videos = 0;
    var skipped = 0;
    var needsRetry = false;
    var anyRan = false;
    var anyFailed = false;
    var anyIneligible = false;
    for (final outcome in outcomes) {
      photos += outcome.uploadedPhotos;
      videos += outcome.uploadedVideos;
      skipped += outcome.skippedUnresolvable;
      needsRetry = needsRetry || outcome.needsRetry;
      anyRan = anyRan || outcome.status == BackupRunStatus.ran;
      anyFailed = anyFailed || outcome.status == BackupRunStatus.failed;
      anyIneligible =
          anyIneligible || outcome.status == BackupRunStatus.ineligible;
    }
    final status = anyRan
        ? BackupRunStatus.ran
        : anyFailed
            ? BackupRunStatus.failed
            : anyIneligible
                ? BackupRunStatus.ineligible
                : outcomes.first.status;
    final label = anyRan
        ? 'Backed up $photos photos, $videos videos'
        : outcomes
            .firstWhere(
              (o) => o.status == status,
              orElse: () => outcomes.first,
            )
            .label;
    return BackupRunOutcome(
      status: status,
      label: label,
      uploadedPhotos: photos,
      uploadedVideos: videos,
      skippedUnresolvable: skipped,
      needsRetry: needsRetry,
    );
  }

  /// Runs one rule inside the background isolate.
  Future<BackupRunOutcome> _runRule(BackupRule rule, {DateTime? now}) async {
    final eligibility = await _backup.isEligibleNow(rule, now: now);
    if (eligibility.isFailure) {
      return BackupRunOutcome(
        status: BackupRunStatus.failed,
        label: eligibility.failureOrNull?.message ?? 'Eligibility failed',
      );
    }
    final verdict = eligibility.dataOrNull!;
    if (!verdict.isEligible) {
      return BackupRunOutcome(
        status: BackupRunStatus.ineligible,
        label: verdict.label,
      );
    }

    final collected = await _backup.collectDueAssets(rule);
    if (collected.isFailure) {
      return BackupRunOutcome(
        status: BackupRunStatus.failed,
        label: collected.failureOrNull?.message ?? 'Scan failed',
      );
    }
    final result = collected.dataOrNull!;
    if (result.uploads.isEmpty) {
      // Stamp the run so the dashboard reports the latest outcome and skips
      // instead of leaving an older failure or run timestamp in place.
      final watermark = await _backup.advanceWatermark(
        rule: rule,
        uploads: const [],
        destFileIdsByAssetId: const {},
        skippedKnown: result.plan.skippedKnown,
        skippedBackfill: result.plan.skippedBackfill,
        skippedCloudAdopted: result.plan.skippedCloudAdopted,
        skippedOversized: result.plan.skippedOversized,
        skippedType: result.plan.skippedType,
        skippedUnreadable: result.skippedUnresolvable,
        planCapped: result.plan.capped,
      );
      // Unreadable assets are permanent skips; only a capped batch or a failed
      // watermark means the next scheduled pass has more work (F2).
      return BackupRunOutcome(
        status: BackupRunStatus.ran,
        label: 'Already up to date',
        skippedUnresolvable: result.skippedUnresolvable,
        needsRetry: result.plan.capped || watermark.isFailure,
      );
    }

    final pathResult = await _backup.ensureBackupPath(
      rule.albumName,
      rule: rule,
    );
    if (pathResult.isFailure) {
      return BackupRunOutcome(
        status: BackupRunStatus.failed,
        label: pathResult.failureOrNull?.message ?? 'Path setup failed',
      );
    }
    final albumFolderId = pathResult.dataOrNull!.albumFolderId;

    final completed = <BackupUploadItem>[];
    final destinationIds = <String, String>{};
    final destinationFolders = <String, String>{};
    final subfolderCache = <String, String>{};
    final metadataBatch = <Map<String, dynamic>>[];
    final seenTaskIds = <String>{};
    var failed = 0;
    // Scan-time unreadable assets are permanent skips; a path that fails to
    // resolve at enqueue time is retried on a later pass.
    final skippedUnresolvable = result.skippedUnresolvable;
    var unresolved = 0;
    var photos = 0;
    var videos = 0;

    for (final upload in result.uploads) {
      final taskId =
          'backup:${upload.asset.assetId}:${upload.asset.fingerprint}';
      if (!seenTaskIds.add(taskId)) continue;
      final resolved = rule.isDirectory
          ? (path: upload.asset.assetId, isTemporary: false)
          : await _resolvePath(upload.asset);
      if (resolved == null) {
        unresolved++;
        continue;
      }
      var folderId = albumFolderId;
      if (rule.isDirectory) {
        final sub = await _backup.ensureSubfolderPath(
          rule,
          upload.asset.relativePath ?? '',
          cache: subfolderCache,
        );
        if (sub.isFailure) {
          return BackupRunOutcome(
            status: BackupRunStatus.failed,
            label: sub.failureOrNull?.message ?? 'Folder setup failed',
          );
        }
        folderId = sub.dataOrNull!;
      }
      final outcome = await _uploads.uploadFile(
        null,
        upload.destinationName,
        folderId,
        (_, __) {},
        filePath: resolved.path,
        fileLength: upload.asset.sizeBytes,
        skipGlobalMetadataUpdate: true,
        // The scheduler emits one "Backup complete" summary; per-file
        // notifications would storm the tray during a backfill (F4).
        suppressCompletionNotification: true,
        taskId: taskId,
      );

      if (resolved.isTemporary) {
        try {
          final tempF = File(resolved.path);
          if (tempF.existsSync()) {
            tempF.deleteSync();
          }
        } catch (_) {}
      }

      if (outcome.isFailure) {
        failed++;
        AppLogger.e(
          'Background backup upload failed for ${upload.asset.assetId}: '
          '${outcome.failureOrNull?.message ?? 'Upload failed'}',
          tag: 'AutoBackup',
        );
        continue;
      }

      final fileMeta = outcome.dataOrNull!;
      final destinationId = fileMeta['file_id'] as String? ??
          fileMeta['metadata_file_id'] as String?;
      if (destinationId == null || destinationId.isEmpty) {
        failed++;
        AppLogger.e(
          'Background backup upload returned no destination id for '
          '${upload.asset.assetId}',
          tag: 'AutoBackup',
        );
        continue;
      }
      completed.add(upload);
      destinationIds[upload.asset.assetId] = destinationId;
      destinationFolders[upload.asset.assetId] = folderId;
      metadataBatch.add(fileMeta);
      if (upload.asset.isVideo) {
        videos++;
      } else {
        photos++;
      }
    }

    if (metadataBatch.isNotEmpty) {
      try {
        await _uploads.commitUploadBatch(metadataBatch);
      } catch (e, st) {
        AppLogger.e(
          'Background backup metadata commit failed: $e',
          tag: 'AutoBackup',
          error: e,
          stackTrace: st,
        );
        failed += completed.length;
        completed.clear();
        destinationIds.clear();
        destinationFolders.clear();
        photos = 0;
        videos = 0;
      }
    }

    var watermarkFailed = false;
    if (completed.isNotEmpty || failed > 0) {
      // Stamp the run even when everything failed, so the dashboard never
      // reports an older result as current.
      final watermark = await _backup.advanceWatermark(
        rule: rule,
        uploads: completed,
        destFileIdsByAssetId: destinationIds,
        destFolderId: albumFolderId,
        destFolderIdsByAssetId: destinationFolders,
        skippedKnown: result.plan.skippedKnown,
        skippedBackfill: result.plan.skippedBackfill,
        skippedCloudAdopted: result.plan.skippedCloudAdopted,
        skippedOversized: result.plan.skippedOversized,
        skippedType: result.plan.skippedType,
        skippedUnreadable: skippedUnresolvable + unresolved,
        failedUploads: failed,
        planCapped: result.plan.capped,
      );
      watermarkFailed = watermark.isFailure;
    }
    await _backup.enforceRetention(rule);

    // Scan-time skips are permanent and never hold the flag (F2). Enqueue
    // failures, upload failures, and capped batches are retried.
    final needsRetry =
        failed > 0 || unresolved > 0 || result.plan.capped || watermarkFailed;
    final hasFailed =
        photos == 0 && videos == 0 && (failed > 0 || unresolved > 0);
    final label = failed > 0
        ? '$failed upload(s) failed'
        : unresolved > 0
            ? 'Could not resolve $unresolved media file(s)'
            : 'Backed up $photos photos, $videos videos';
    return BackupRunOutcome(
      status: hasFailed ? BackupRunStatus.failed : BackupRunStatus.ran,
      label: label,
      uploadedPhotos: photos,
      uploadedVideos: videos,
      skippedUnresolvable: skippedUnresolvable + unresolved,
      needsRetry: needsRetry,
    );
  }

  /// Resolves a MediaStore asset to a native or temporary upload path.
  static Future<({String path, bool isTemporary})?> _resolveAssetPath(
    BackupAsset asset,
  ) async {
    if (!PlatformSupport.supportsDeviceMediaLibrary) return null;
    try {
      final fast = DeviceMediaScanner.resolveFastDirectPath(
        relativePath: asset.relativePath,
        title: asset.title,
      );
      if (fast != null) return fast;

      final entity = await AssetEntity.fromId(asset.assetId);
      if (entity == null) return null;
      final resolved = await DeviceMediaScanner.resolveUploadPath(entity);
      return (path: resolved.$1, isTemporary: resolved.$2);
    } catch (e) {
      AppLogger.w(
        'Background backup path resolve failed ${asset.assetId}: $e',
        tag: 'AutoBackup',
      );
      return null;
    }
  }
}
