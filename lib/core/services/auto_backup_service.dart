/*
 * File: auto_backup_service.dart
 * Description: Bridge between the pure auto-backup engine and
 * device/cloud integrations (MediaStore scan, Backup folders, ledger).
 * Safe for the configured Android WorkManager foreground worker and the app
 * foreground pipeline.
 */

import 'package:hive/hive.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_ledger.dart';
import 'package:telstorage/core/services/auto_backup_sources.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/backup_run_stats.dart';
import 'package:telstorage/core/services/backup_rule_persistence.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/power_state.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';

/// Foreground backup service wiring scan, folders, eligibility, retention.
///
/// Thin I/O shell around the pure engine: [collectDueAssets] scans the
/// MediaStore and diffs against the ledger, [ensureBackupPath] resolves the
/// destination folders, [advanceWatermark] persists completions, and
/// [enforceRetention] trims ledger-backed files. All async work returns
/// [Result]. Folder creation and deletions need the Telegram stack, so this
/// the WorkManager isolate until its dependencies are rebuilt there by the
/// background runner.
class AutoBackupService {
  /// Maximum ledger rows before LRU eviction (E5).
  static const int maxLedgerEntries = 5000;

  /// Per-run caps bounding Telegram flood risk (E1).
  static const int defaultMaxItems = 200;

  /// Per-run byte budget (2 GB).
  static const int defaultMaxBytes = 2147483648;

  /// MediaStore page size bounding RAM (mirrors the media picker).
  static const int scanPageSize = 60;

  /// Safety ceiling stopping a runaway scan (500 pages x 60 assets).
  static const int maxScanPages = 500;

  final Box<BackupLedgerEntry>? _ledgerBox;
  final HiveService _hive;
  final FileManagerService? _files;
  final BackupRequestPermission _requestPermission;
  final BackupHasPermission _hasPermission;
  final BackupLoadAlbums _loadAlbums;
  final BackupLoadPage _loadPage;
  final UnmeteredProvider _isUnmetered;
  final ChargingStateProvider _isCharging;

  /// Constructs AutoBackupService with injectable hooks for tests.
  AutoBackupService({
    Box<BackupLedgerEntry>? ledgerBox,
    HiveService? hive,
    FileManagerService? fileManager,
    BackupRequestPermission? requestPermission,
    BackupHasPermission? hasPermission,
    BackupLoadAlbums? loadAlbums,
    BackupLoadPage? loadPage,
    UnmeteredProvider? isUnmetered,
    ChargingStateProvider? isCharging,
  })  : _ledgerBox = ledgerBox,
        _hive = hive ?? HiveService.instance,
        _files = fileManager,
        _requestPermission =
            requestPermission ?? DeviceMediaScanner.requestPermission,
        // When callers inject only the legacy request hook, use it as the
        // permission seam too (mostly useful for existing test doubles).
        // Production uses PhotoManager's separate non-prompting status check.
        _hasPermission = hasPermission ??
            requestPermission ??
            DeviceMediaScanner.hasPermission,
        _loadAlbums = loadAlbums ?? DeviceMediaScanner.loadAlbums,
        _loadPage = loadPage ??
            ((album, page, pageSize) => DeviceMediaScanner.loadAlbumMedia(
                  album,
                  page: page,
                  pageSize: pageSize,
                )),
        _isUnmetered = isUnmetered ?? Connectivity.isUnmetered,
        // F1: unknown charging state is treated as NOT charging (fail closed).
        // A backup requiring charging must never run when the charging state
        // cannot be determined.
        _isCharging = isCharging ?? PowerState.isCharging;

  /// Resolves the ledger box keyed by asset id (opened in main.dart).
  Box<BackupLedgerEntry> get _ledger =>
      _ledgerBox ?? Hive.box<BackupLedgerEntry>(AppConstants.backupLedgerBox);

  /// Evaluates whether [rule] may run now (no permission prompt here).
  ///
  /// Order: disabled, window (C7 midnight wrap via isInWindow), unmetered
  /// (C4), charging (F1 advisory). Permission is gated in [collectDueAssets]
  /// (F2) so background due-checks never prompt the user.
  Future<Result<BackupEligibility>> isEligibleNow(
    BackupRule rule, {
    DateTime? now,
  }) async {
    try {
      if (!rule.enabled) {
        return const Success(BackupEligibility(BackupBlockReason.disabled));
      }
      if (!rule.isDirectory && !await _hasPermission()) {
        return const Success(
            BackupEligibility(BackupBlockReason.permissionDenied));
      }
      if (!rule.isInWindow(now ?? DateTime.now())) {
        return const Success(
            BackupEligibility(BackupBlockReason.outsideWindow));
      }
      if (rule.wifiOnly && !await _isUnmetered()) {
        return const Success(BackupEligibility(BackupBlockReason.metered));
      }
      if (rule.chargingOnly && !await _isCharging()) {
        return const Success(BackupEligibility(BackupBlockReason.notCharging));
      }
      return const Success(BackupEligibility(BackupBlockReason.ready));
    } catch (e, st) {
      AppLogger.w('Eligibility check failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Eligibility check failed: $e', e));
    }
  }

  /// Eligibility check for manual "Back up now" — bypasses window, Wi-Fi,
  /// and charging gates. Keeps enabled + permission checks.
  Future<Result<BackupEligibility>> isEligibleNowManual(
    BackupRule rule, {
    DateTime? now,
  }) async {
    try {
      if (!rule.enabled) {
        return const Success(BackupEligibility(BackupBlockReason.disabled));
      }
      if (!rule.isDirectory && !await _requestPermission()) {
        return const Success(
            BackupEligibility(BackupBlockReason.permissionDenied));
      }
      // Manual run: skip window, unmetered, charging checks.
      return const Success(BackupEligibility(BackupBlockReason.ready));
    } catch (e, st) {
      AppLogger.w('Manual eligibility check failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Eligibility check failed: $e', e));
    }
  }

  /// Scans the rule album, diffs against the ledger, plans one run.
  ///
  /// Gates on permission (F2: deny yields a Failure, never a crash).
  /// Enumerates in 60-asset pages, converts to [BackupAsset] DTOs with no
  /// file reads, persists path/cloud adoptions immediately, and applies
  /// per-run caps (E1/E2).
  Future<Result<BackupCollectResult>> collectDueAssets(
    BackupRule rule, {
    int maxItems = defaultMaxItems,
    int maxBytes = defaultMaxBytes,
    bool includeBackfill = false,
  }) async {
    try {
      if (!rule.enabled) {
        return const Success(BackupCollectResult(
          plan: BackupPlan(uploads: [], adoptions: []),
        ));
      }
      final List<BackupAsset> scannedAssets;
      final int skippedUnresolvable;
      if (rule.isDirectory) {
        if (PlatformSupport.isWeb) {
          return const Failure(
              UnknownFailure('Folder backup is not available in the browser'));
        }
        final scanned = await scanBackupDirectory(
          rule,
          maxFiles: maxScanPages * scanPageSize,
        );
        scannedAssets = scanned.assets;
        skippedUnresolvable = scanned.skippedUnresolvable;
      } else {
        if (!PlatformSupport.supportsDeviceMediaLibrary) {
          return const Failure(UnknownFailure(
              'Device media backup is not available on this platform'));
        }
        if (!await _hasPermission()) {
          return const Failure(UnknownFailure('Permission needed'));
        }
        final albums = await _loadAlbums();
        final album = findBackupAlbum(albums, rule.albumName);
        if (album == null) {
          return Failure(NotFoundFailure('Album "${rule.albumName}" missing'));
        }
        final scanned = await scanAlbumAssets(
          album,
          loadPage: _loadPage,
          pageSize: scanPageSize,
          maxPages: maxScanPages,
        );
        scannedAssets = scanned.assets;
        skippedUnresolvable = scanned.skippedUnresolvable;
      }
      final cloudByName = rule.isDirectory
          ? cloudTreeFilesByPath(_hive, rule.albumFolderId)
          : cloudFilesByName(_hive, rule.albumFolderId);
      // Every file id still present locally; a ledger row whose copy was
      // deleted in-app must be re-queued, not skipped (invariant A6).
      final existingCloudFileIds = <String>{
        for (final file in _hive.allFiles) file.fileId,
      };
      final byId = <String, BackupLedgerEntry>{};
      final byPath = <String, BackupLedgerEntry>{};
      final rootPath = (rule.sourcePath ?? '').replaceAll('\\', '/');
      final rootPrefix =
          rootPath.isEmpty || rootPath.endsWith('/') ? rootPath : '$rootPath/';
      for (final entry in _ledger.values) {
        // Scope directory rows to this tree; album rows to this folder.
        if (rule.isDirectory &&
            (rootPrefix.isEmpty ||
                !entry.assetId.replaceAll('\\', '/').startsWith(rootPrefix))) {
          continue;
        }
        // An unresolved album rule cannot claim folder-scoped rows yet; only
        // legacy unscoped rows are safe to match until the folder is known.
        if (!rule.isDirectory &&
            entry.destFolderId != null &&
            entry.destFolderId != rule.albumFolderId) {
          continue;
        }
        byId[entry.assetId] = entry;
        final path = entry.lastKnownPath;
        if (path != null) byPath[path] = entry;
      }
      final plan = planRun(
        rule: rule,
        assets: scannedAssets,
        ledgerByAssetId: byId,
        ledgerByPath: byPath,
        cloudFilesByName: cloudByName,
        existingCloudFileIds: existingCloudFileIds,
        includeBackfill: includeBackfill,
        maxItems: maxItems,
        maxBytes: maxBytes,
      );
      await persistAdoptions(_ledger, plan.adoptions, rule);
      return Success(BackupCollectResult(
        plan: plan,
        skippedUnresolvable: skippedUnresolvable,
      ));
    } catch (e, st) {
      AppLogger.w('Backup scan failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Backup scan failed: $e', e));
    }
  }

  /// Resolves `root/Backup/<Album>` idempotently, adopting collisions (D5).
  ///
  /// Adopts an existing root `Backup` folder, creates it only when missing,
  /// then matches-or-creates the sanitized album child. Caches both ids on
  /// [rule]. Foreground only.
  Future<Result<BackupPath>> ensureBackupPath(
    String albumName, {
    BackupRule? rule,
  }) async {
    try {
      final files = _files;
      if (files == null) {
        return const Failure(
            UnknownFailure('FileManager missing for backup folders'));
      }
      final sanitized = FolderTraversalService.sanitizeSegment(albumName);
      var folders = _hive.allFolders;
      var matches =
          folders.where((f) => f.name == 'Backup' && f.parentId == null);
      var backupId = matches.isNotEmpty ? matches.first.id : null;
      if (backupId == null) {
        await files.createFolder('Backup');
        folders = _hive.allFolders;
        matches =
            folders.where((f) => f.name == 'Backup' && f.parentId == null);
        if (matches.isEmpty) {
          return const Failure(
              UnknownFailure('Could not resolve Backup folder'));
        }
        backupId = matches.first.id;
      }
      final resolvedBackupId = backupId;
      var albumMatches = folders.where(
        (f) => f.parentId == resolvedBackupId && f.name == sanitized,
      );
      var albumId = albumMatches.isNotEmpty ? albumMatches.first.id : null;
      if (albumId == null) {
        await files.createFolder(sanitized, parentId: resolvedBackupId);
        folders = _hive.allFolders;
        albumMatches = folders.where(
          (f) => f.parentId == resolvedBackupId && f.name == sanitized,
        );
        if (albumMatches.isEmpty) {
          return const Failure(
              UnknownFailure('Could not resolve backup album folder'));
        }
        albumId = albumMatches.first.id;
      }
      if (rule != null) {
        rule.backupFolderId = resolvedBackupId;
        rule.albumFolderId = albumId;
        await _saveRule(rule);
      }
      return Success(BackupPath(
        backupFolderId: resolvedBackupId,
        albumFolderId: albumId,
      ));
    } catch (e, st) {
      AppLogger.w('Backup path setup failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Backup path setup failed: $e', e));
    }
  }

  /// Persists ledger rows for completed uploads only (never batch end).
  ///
  /// Skips assets missing from [destFileIdsByAssetId] so uncompleted items
  /// keep no ledger entry (E4). Deletes replaced cloud copies for edited
  /// assets (A3) best-effort, then evicts the ledger LRU (E5) and stamps
  /// the rule run outcome and skip breakdown ([stampRunStats]).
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
  }) async {
    try {
      final now = DateTime.now();
      var completed = 0;
      for (final upload in uploads) {
        final destFileId = destFileIdsByAssetId[upload.asset.assetId];
        if (destFileId == null) continue;
        final replaced = upload.replacesFileId;
        var replacedDeleted = false;
        if (deleteReplaced && replaced != null && _files != null) {
          try {
            await _files.deleteFile(replaced);
            replacedDeleted = true;
          } catch (e) {
            AppLogger.w('Backup: replaced delete failed $replaced: $e',
                tag: 'AutoBackup');
          }
        }
        await recordUploadedAsset(
          _ledger,
          upload: upload,
          destFileId: destFileId,
          destFolderId: destFolderIdsByAssetId?[upload.asset.assetId] ??
              destFolderId ??
              rule.albumFolderId,
          replacedDestFileId: replacedDeleted ? replaced : null,
          now: now,
        );
        completed++;
      }
      await evictLedgerIfNeeded(_ledger, maxEntries: maxLedgerEntries);
      stampRunStats(
        rule,
        now: now,
        completed: completed,
        failed: failedUploads,
        skippedKnown: plan?.skippedKnown ?? skippedKnown,
        skippedBackfill: plan?.skippedBackfill ?? skippedBackfill,
        skippedCloudAdopted: plan?.skippedCloudAdopted ?? skippedCloudAdopted,
        skippedOversized: plan?.skippedOversized ?? skippedOversized,
        skippedType: plan?.skippedType ?? skippedType,
        skippedUnreadable: skippedUnreadable,
        planCapped: planCapped || (plan?.capped ?? false),
      );
      await _saveRule(rule);
      return const Success(null);
    } catch (e, st) {
      AppLogger.w('Backup watermark failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Backup watermark failed: $e', e));
    }
  }

  /// Deletes oldest ledger-backed files beyond keep-last-N (D7).
  ///
  /// Only files attributed via the ledger inside the album folder are ever
  /// deleted; manual uploads are untouched. Ledger rows for deleted copies
  /// are pruned so the next scan does not re-queue them (A6).
  Future<Result<int>> enforceRetention(BackupRule rule) async {
    try {
      if (rule.retentionKeepLast <= 0) return const Success(0);
      final albumFolderId = rule.albumFolderId;
      if (albumFolderId == null) {
        return const Failure(
            NotFoundFailure('Backup path missing for retention'));
      }
      final files = _files;
      if (files == null) {
        return const Failure(
            UnknownFailure('FileManager missing for retention'));
      }
      final folderFiles = rule.isDirectory
          ? FolderTraversalService.resolveDescendants(
              targetFolderId: albumFolderId,
              allFolders: _hive.allFolders,
              allFiles: _hive.allFiles,
            ).map((item) => item.file).toList()
          : _hive.filesInFolder(albumFolderId);
      final ledgerFileIds = <String>{};
      for (final entry in _ledger.values) {
        final id = entry.destFileId;
        if (id != null) ledgerFileIds.add(id);
      }
      final doomed = selectRetentionDeletions(
        folderFiles: folderFiles,
        keepLast: rule.retentionKeepLast,
        ledgerFileIds: ledgerFileIds,
      );
      var deleted = 0;
      final deletedIds = <String>{};
      for (final file in doomed) {
        try {
          await files.deleteFile(file.fileId);
          deleted++;
          deletedIds.add(file.fileId);
        } catch (e) {
          AppLogger.w('Backup: retention delete failed ${file.fileId}: $e',
              tag: 'AutoBackup');
        }
      }
      if (deletedIds.isNotEmpty) {
        for (final entry in _ledger.values.toList()) {
          if (entry.destFileId != null &&
              deletedIds.contains(entry.destFileId)) {
            await _ledger.delete(entry.assetId);
          }
        }
      }
      return Success(deleted);
    } catch (e, st) {
      AppLogger.w('Backup retention failed: $e',
          tag: 'AutoBackup', error: e, stackTrace: st);
      return Failure(UnknownFailure('Backup retention failed: $e', e));
    }
  }

  /// Persists a rule when it lives in the rules box, else a no-op.
  ///
  /// Unit tests build detached rules (not added to any box); calling
  /// [HiveObject.save] on those throws, so only attached rules persist.
  /// Field mutations still apply in memory for both cases.
  Future<void> _saveRule(BackupRule rule) async {
    try {
      await saveBackupRuleIfPresent(rule);
    } catch (e) {
      AppLogger.w('Backup: rule save skipped: $e', tag: 'AutoBackup');
    }
  }

  /// Resolves `root/Backup/<Album>/<subfolders…>` for one tree-relative
  /// directory, creating missing segments idempotently. [cache] memoizes
  /// resolved ids for the duration of a run.
  Future<Result<String>> ensureSubfolderPath(
    BackupRule rule,
    String relativeDir, {
    Map<String, String>? cache,
  }) =>
      resolveBackupSubfolderPath(
        rule: rule,
        relativeDir: relativeDir,
        hive: _hive,
        files: _files,
        cache: cache,
      );
}
