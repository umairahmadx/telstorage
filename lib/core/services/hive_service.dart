/*
 * File: hive_service.dart
 * Description: Local cache management and defensive box initialization with quarantine preservation for corrupted storage states.
 */

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import '../constants/app_constants.dart';
import '../events/domain_event_bus.dart';
import '../models/backup_ledger_entry.dart';
import '../models/backup_rule.dart';
import '../models/download_job.dart';
import '../models/file_record.dart';
import '../models/folder_record.dart';
import '../models/pending_action.dart';
import '../utils/app_logger.dart';

/// Local cache management using Hive
class HiveService {
  static final HiveService instance = HiveService._();
  HiveService._();

  /// Defensively opens a Hive box, catching corrupted disk writes,
  /// preserving quarantine backups for critical state (e.g. pending_actions),
  /// and recreating a clean box without crashing the app on startup.
  static Future<Box<T>> openBoxDefensively<T>(
    String boxName, {
    bool preserveQuarantine = false,
    String? directory,
  }) async {
    var effectiveDirectory = directory;
    if (effectiveDirectory == null && !kIsWeb) {
      try {
        effectiveDirectory = (await getApplicationDocumentsDirectory()).path;
      } catch (_) {}
    }
    final boxFilePath =
        effectiveDirectory == null ? null : '$effectiveDirectory/$boxName.hive';
    Uint8List? preOpenBytes;

    if (boxFilePath != null) {
      final file = File(boxFilePath);
      try {
        if (await file.exists() && await file.length() > 0) {
          preOpenBytes = await file.readAsBytes();
        }
      } catch (_) {}
    }

    try {
      if (Hive.isBoxOpen(boxName)) {
        return Hive.box<T>(boxName);
      }

      final box = await Hive.openBox<T>(boxName);

      // Detect if Hive silently truncated corrupted frames to empty
      if (preOpenBytes != null && preOpenBytes.isNotEmpty && box.isEmpty) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        String? quarantinedPath;

        if (preserveQuarantine && effectiveDirectory != null) {
          quarantinedPath =
              '$effectiveDirectory/$boxName.hive.corrupted_$timestamp';
          try {
            await File(quarantinedPath).writeAsBytes(preOpenBytes, flush: true);
          } catch (e) {
            AppLogger.e(
              'Failed to save quarantine file: $e',
              tag: 'HiveService',
            );
          }

          AppLogger.w(
            'Critical box "$boxName" contained data on disk but was recovered empty. Quarantined original to $quarantinedPath',
            tag: 'HiveService',
          );

          DomainEventBus.instance.fire(
            CriticalBoxCorruptedEvent(
              boxName: boxName,
              quarantinedPath: quarantinedPath,
            ),
          );
        } else {
          AppLogger.w(
            'Cache box "$boxName" was corrupted and reset to empty state.',
            tag: 'HiveService',
          );
          DomainEventBus.instance.fire(
            PartitionCacheCorruptedEvent(boxName: boxName),
          );
        }
      }

      return box;
    } catch (e, stack) {
      AppLogger.e(
        'Hive box "$boxName" failed to open (fatal disk corruption): $e',
        tag: 'HiveService',
        error: e,
        stackTrace: stack,
      );

      String? quarantinedPath;
      var quarantineSaved = false;
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      if (preserveQuarantine &&
          preOpenBytes != null &&
          preOpenBytes.isNotEmpty &&
          effectiveDirectory != null) {
        quarantinedPath =
            '$effectiveDirectory/$boxName.hive.corrupted_$timestamp';
        try {
          await File(quarantinedPath).writeAsBytes(preOpenBytes, flush: true);
          quarantineSaved = true;
        } catch (e) {
          AppLogger.e(
            'Failed to save quarantine file: $e',
            tag: 'HiveService',
          );
        }

        DomainEventBus.instance.fire(
          CriticalBoxCorruptedEvent(
            boxName: boxName,
            quarantinedPath: quarantinedPath,
          ),
        );
      } else {
        DomainEventBus.instance.fire(
          PartitionCacheCorruptedEvent(boxName: boxName),
        );
      }

      final resetOriginal =
          boxFilePath != null && (!preserveQuarantine || quarantineSaved);
      if (resetOriginal) {
        try {
          final original = File(boxFilePath);
          if (await original.exists()) await original.delete();
        } catch (_) {}
        return await Hive.openBox<T>(boxName, path: effectiveDirectory);
      }

      final recoveryDir = effectiveDirectory != null
          ? '$effectiveDirectory/recovered_$timestamp'
          : null;
      if (recoveryDir != null) {
        try {
          await Directory(recoveryDir).create(recursive: true);
        } catch (_) {}
      }

      return await Hive.openBox<T>(
        boxName,
        path: recoveryDir,
      );
    }
  }

  Box<FileRecord> get _files => Hive.box<FileRecord>(AppConstants.filesBox);
  Box<FolderRecord> get _folders =>
      Hive.box<FolderRecord>(AppConstants.foldersBox);
  Box<int> get _partitionSyncBox =>
      Hive.box<int>(AppConstants.partitionSyncBox);

  ValueListenable<Box<FileRecord>> get filesListenable => _files.listenable();
  ValueListenable<Box<FolderRecord>> get foldersListenable =>
      _folders.listenable();

  // ── File Operations ──────────────────────────────────────

  List<FileRecord> filesInFolder(String? folderId) {
    return _files.values.where((f) => f.folderId == folderId).toList();
  }

  List<FileRecord> recentFiles(int n) {
    final all = _files.values.toList()
      ..sort((a, b) {
        final cmp = b.uploadedAt.compareTo(a.uploadedAt);
        if (cmp != 0) return cmp;
        return b.fileId.compareTo(a.fileId);
      });
    return all.take(n).toList();
  }

  FileRecord? getFile(String fileId) {
    return _files.get(fileId);
  }

  Future<void> saveFile(FileRecord record) async {
    await _files.put(record.fileId, record);
  }

  Future<void> updateFile(
    String fileId, {
    String? name,

    /// Pass [AppConstants.rootFolderSentinelId] to move the file to the root folder.
    String? folderId,
    bool clearFolderId = false,
    int? metadataMsgId,
    String? metadataFileId,
  }) async {
    final record = _files.get(fileId);
    if (record == null) return;

    if (name != null) record.name = name;
    if (clearFolderId) {
      record.folderId = null;
    } else if (folderId != null &&
        folderId != AppConstants.rootFolderSentinelId) {
      record.folderId = folderId;
    } else if (folderId == AppConstants.rootFolderSentinelId) {
      record.folderId = null;
    }
    if (metadataMsgId != null) record.metadataMessageId = metadataMsgId;
    if (metadataFileId != null) record.metadataFileId = metadataFileId;

    await record.save();
  }

  Future<void> deleteFile(String fileId) async {
    await _files.delete(fileId);
  }

  // ── Folder Operations ────────────────────────────────────

  List<FolderRecord> subfolders(String? parentId) {
    return _folders.values.where((f) => f.parentId == parentId).toList();
  }

  FolderRecord? getFolder(String folderId) {
    return _folders.get(folderId);
  }

  Future<void> saveFolder(FolderRecord record) async {
    await _folders.put(record.id, record);
  }

  Future<void> renameFolder(String folderId, String newName) async {
    final record = _folders.get(folderId);
    if (record == null) return;

    record.name = newName;
    await record.save();
  }

  Future<void> moveFolder(String folderId, String? parentId) async {
    final record = _folders.get(folderId);
    if (record == null) return;

    record.parentId = parentId;
    await record.save();
  }

  Future<void> deleteFolder(String folderId) async {
    await _folders.delete(folderId);
  }

  // ── Stats ────────────────────────────────────────────────

  int get totalFiles => _files.length;
  int get totalFolders => _folders.length;

  List<FileRecord> get allFiles => _files.values.toList();
  List<FolderRecord> get allFolders => _folders.values.toList();

  double get totalSizeMb {
    return _files.values.fold(0.0, (sum, file) => sum + file.sizeMb);
  }

  // ── High-Throughput Batch Writes ─────────────────────────

  Future<void> saveFilesBatch(List<FileRecord> records) async {
    if (records.isEmpty) return;
    final Map<String, FileRecord> entries = {
      for (final r in records) r.fileId: r,
    };
    await _files.putAll(entries);
  }

  Future<void> saveFoldersBatch(List<FolderRecord> records) async {
    if (records.isEmpty) return;
    final Map<String, FolderRecord> entries = {
      for (final r in records) r.id: r,
    };
    await _folders.putAll(entries);
  }

  Future<void> replaceFilesInFolder(
      String? folderId, List<FileRecord> newRecords) async {
    final existingIds = _files.values
        .where((f) => f.folderId == folderId)
        .map((f) => f.fileId)
        .toList();
    if (existingIds.isNotEmpty) {
      await _files.deleteAll(existingIds);
    }
    await saveFilesBatch(newRecords);
  }

  // ── Partition Sync ETag State ─────────────────────────────

  int? getFolderPartitionMessageId(String folderId) {
    if (!Hive.isBoxOpen(AppConstants.partitionSyncBox)) return null;
    return _partitionSyncBox.get(folderId);
  }

  Future<void> setFolderPartitionMessageId(
      String folderId, int messageId) async {
    if (!Hive.isBoxOpen(AppConstants.partitionSyncBox)) return;
    await _partitionSyncBox.put(folderId, messageId);
  }

  Future<void> removeFolderPartitionMessageId(String folderId) async {
    if (!Hive.isBoxOpen(AppConstants.partitionSyncBox)) return;
    await _partitionSyncBox.delete(folderId);
  }

  // ── Compaction & Memory Optimization ─────────────────────

  /// Compacts a specific open Hive box to reclaim disk space from deleted/overwritten entries.
  Future<void> compactBox<T>(String boxName) async {
    try {
      if (Hive.isBoxOpen(boxName)) {
        await Hive.box<T>(boxName).compact();
        AppLogger.d('Compacted box: $boxName', tag: 'HiveService');
      }
    } catch (e, stack) {
      AppLogger.w('Failed to compact box $boxName: $e',
          tag: 'HiveService', error: e, stackTrace: stack);
    }
  }

  /// Compacts all core TelStorage Hive boxes (files, folders, partitions, downloads, pending actions).
  Future<void> compactAll() async {
    try {
      if (Hive.isBoxOpen(AppConstants.filesBox)) await _files.compact();
    } catch (_) {}
    try {
      if (Hive.isBoxOpen(AppConstants.foldersBox)) await _folders.compact();
    } catch (_) {}
    try {
      if (Hive.isBoxOpen(AppConstants.partitionSyncBox)) {
        await _partitionSyncBox.compact();
      }
    } catch (_) {}
    try {
      if (Hive.isBoxOpen(AppConstants.downloadsBox)) {
        await Hive.box<DownloadJob>(AppConstants.downloadsBox).compact();
      }
    } catch (_) {}
    try {
      if (Hive.isBoxOpen(AppConstants.pendingActionsBox)) {
        await Hive.box<PendingAction>(AppConstants.pendingActionsBox).compact();
      }
    } catch (_) {}
    try {
      if (Hive.isBoxOpen(AppConstants.errorLogsBox)) {
        await Hive.box(AppConstants.errorLogsBox).compact();
      }
    } catch (_) {}
    AppLogger.i('Hive compaction completed for all open boxes.',
        tag: 'HiveService');
  }

  // ── Clear All ────────────────────────────────────────────

  Future<void> clearAll() async {
    await _files.clear();
    await _folders.clear();
    if (Hive.isBoxOpen(AppConstants.partitionSyncBox)) {
      await _partitionSyncBox.clear();
    }
    // Clear queued/transfer state so a reset or logout never resumes prior-account work.
    if (Hive.isBoxOpen(AppConstants.downloadsBox)) {
      await Hive.box<DownloadJob>(AppConstants.downloadsBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.webSharesBox)) {
      await Hive.box(AppConstants.webSharesBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.uploadChunksBox)) {
      await Hive.box(AppConstants.uploadChunksBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.pendingActionsBox)) {
      await Hive.box<PendingAction>(AppConstants.pendingActionsBox).clear();
    }
    // Clear auto-backup related boxes so a reset never leaks prior-account state.
    if (Hive.isBoxOpen(AppConstants.backupRulesBox)) {
      await Hive.box<BackupRule>(AppConstants.backupRulesBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.backupLedgerBox)) {
      await Hive.box<BackupLedgerEntry>(AppConstants.backupLedgerBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.autoBackupStateBox)) {
      await Hive.box<bool>(AppConstants.autoBackupStateBox).clear();
    }
    if (Hive.isBoxOpen(AppConstants.backupRunLeaseBox)) {
      await Hive.box<String>(AppConstants.backupRunLeaseBox).clear();
    }
  }
}
