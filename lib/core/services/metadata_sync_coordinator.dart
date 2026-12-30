/*
 * File: metadata_sync_coordinator.dart
 * Description: Debounced coordinator for metadata partition syncs and pinned catalog updates to prevent rapid sequential Telegram API calls and 429 rate limits.
 */

import 'dart:async';
import '../constants/app_constants.dart';
import '../models/app_metadata.dart';
import '../utils/app_logger.dart';
import 'metadata_partition_service.dart';
import 'metadata_service.dart';

/// Models a pending file removal mutation in the debounce queue.
class _PendingRemoval {
  final String fileId;
  final double sizeMb;
  final String mimeType;
  final String? folderId;

  const _PendingRemoval({
    required this.fileId,
    required this.sizeMb,
    required this.mimeType,
    this.folderId,
  });
}

/// Models a pending file reference update (rename/move) in the debounce queue.
class _PendingUpdate {
  final FileRef ref;
  final String? oldFolderId;
  final bool folderChanged;

  const _PendingUpdate({
    required this.ref,
    this.oldFolderId,
    this.folderChanged = false,
  });
}

/// Debounces and coalesces partition sync and pinned metadata updates to Telegram.
///
/// Prevents repetitive, sequential HTTP requests when files are uploaded, moved,
/// or deleted in rapid succession, thereby preventing Telegram 429 flood waits.
class MetadataSyncCoordinator {
  final MetadataService _metadataService;
  final MetadataPartitionService _partitionService;
  final Duration debounceDuration;

  final Map<String, Map<String, dynamic>> _pendingAdditions = {};
  final Map<String, _PendingRemoval> _pendingRemovals = {};
  final Map<String, _PendingUpdate> _pendingUpdates = {};

  Timer? _debounceTimer;
  Future<void>? _activeFlush;
  int _debounceGeneration = 0;
  Duration? _retryDelay;

  MetadataSyncCoordinator(
    this._metadataService,
    this._partitionService, {
    this.debounceDuration = const Duration(milliseconds: 1500),
  });

  /// Whether any metadata or partition mutations are pending flush.
  bool get hasPending =>
      _pendingAdditions.isNotEmpty ||
      _pendingRemovals.isNotEmpty ||
      _pendingUpdates.isNotEmpty;

  /// Total count of pending mutations across additions, removals, and updates.
  int get pendingCount =>
      _pendingAdditions.length +
      _pendingRemovals.length +
      _pendingUpdates.length;

  /// Enqueues a newly uploaded file record for debounced metadata and partition commit.
  void enqueueAddFile(
    Map<String, dynamic> fileData, {
    bool debounce = true,
  }) {
    final fileId = fileData['file_id'] as String;
    // If it was marked for removal previously, cancel out removal. Any older
    // pending update is superseded by this fresh addition snapshot.
    _pendingRemovals.remove(fileId);
    _pendingUpdates.remove(fileId);
    _pendingAdditions[fileId] = Map<String, dynamic>.from(fileData);

    if (debounce) {
      _scheduleDebounce();
    }
  }

  /// Enqueues a file removal for debounced metadata and partition commit.
  void enqueueRemoveFile(
    String fileId,
    double sizeMb,
    String mimeType, {
    String? folderId,
    bool debounce = true,
  }) {
    // If it was pending addition in the same burst, remove without remote roundtrip
    if (_pendingAdditions.remove(fileId) != null) {
      _pendingUpdates.remove(fileId);
      return;
    }

    final priorUpdate = _pendingUpdates.remove(fileId);
    final existingRemoval = _pendingRemovals[fileId];
    // A pending move has not been committed remotely yet, so remove from its
    // original source partition rather than the optimistic destination.
    final removalFolderId = existingRemoval != null
        ? existingRemoval.folderId
        : (priorUpdate != null && priorUpdate.folderChanged
            ? priorUpdate.oldFolderId
            : folderId);
    _pendingRemovals[fileId] = _PendingRemoval(
      fileId: fileId,
      sizeMb: sizeMb,
      mimeType: mimeType,
      folderId: removalFolderId,
    );

    if (debounce) {
      _scheduleDebounce();
    }
  }

  /// Enqueues a file reference update (rename/move) for debounced commit.
  void enqueueUpdateFileRef(
    FileRef ref, {
    String? oldFolderId,
    bool folderChanged = false,
    bool debounce = true,
  }) {
    final pendingAddition = _pendingAdditions[ref.fileId];
    if (pendingAddition != null) {
      // The file has not reached remote metadata yet, so fold rename/move
      // fields into the pending addition instead of flushing a stale copy.
      pendingAddition['name'] = ref.name;
      pendingAddition['folder_id'] = ref.folderId;
      pendingAddition['metadata_file_id'] = ref.metaFileId;
      if (ref.sizeMb != null) pendingAddition['size_mb'] = ref.sizeMb;
      if (ref.mimeType != null) pendingAddition['mime_type'] = ref.mimeType;
      if (ref.uploadedAt != null) {
        pendingAddition['uploaded_at'] = ref.uploadedAt;
      }
      if (ref.chunkCount != null) {
        pendingAddition['chunk_count'] = ref.chunkCount;
      }
      if (ref.sha256 != null) pendingAddition['sha256'] = ref.sha256;
      if (ref.metadataMessageId != null) {
        pendingAddition['metadata_message_id'] = ref.metadataMessageId;
      }
      if (ref.thumbnailFileId != null) {
        pendingAddition['thumbnail_file_id'] = ref.thumbnailFileId;
      }
      _pendingUpdates.remove(ref.fileId);
    } else {
      final priorUpdate = _pendingUpdates[ref.fileId];
      final preservePriorMove = priorUpdate?.folderChanged == true;
      _pendingUpdates[ref.fileId] = _PendingUpdate(
        ref: ref,
        oldFolderId: preservePriorMove
            ? priorUpdate!.oldFolderId
            : (oldFolderId ?? priorUpdate?.oldFolderId),
        folderChanged: folderChanged || preservePriorMove,
      );
    }

    if (debounce) {
      _scheduleDebounce();
    }
  }

  void _scheduleDebounce() {
    _debounceTimer?.cancel();
    final generation = ++_debounceGeneration;
    final delay = _retryDelay ?? debounceDuration;
    _debounceTimer = Timer(delay, () {
      _debounceTimer = null;
      flush().then((_) {
        _retryDelay = null;
      }).catchError((e) {
        AppLogger.w('Debounced metadata flush failed: $e',
            tag: 'MetadataSyncCoordinator');
        if (generation != _debounceGeneration || !hasPending) return;
        final next = delay * 2;
        _retryDelay = next > const Duration(minutes: 1)
            ? const Duration(minutes: 1)
            : next;
        _scheduleDebounce();
      });
    });
  }

  /// Flushes all pending additions, removals, and updates immediately in a coalesced batch.
  Future<void> flush() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;

    if (!hasPending) {
      _retryDelay = null;
      return;
    }

    final previousFlush = _activeFlush;
    final completer = Completer<void>();
    _activeFlush = completer.future;

    if (previousFlush != null) {
      await previousFlush.catchError((_) {});
    }

    var additions = <Map<String, dynamic>>[];
    var removals = <_PendingRemoval>[];
    var updates = <_PendingUpdate>[];
    try {
      if (!hasPending) return;

      // Extract snapshots of pending changes
      additions = List<Map<String, dynamic>>.from(_pendingAdditions.values);
      removals = List<_PendingRemoval>.from(_pendingRemovals.values);
      updates = List<_PendingUpdate>.from(_pendingUpdates.values);

      _pendingAdditions.clear();
      _pendingRemovals.clear();
      _pendingUpdates.clear();

      AppLogger.d(
        'Flushing coalesced metadata: ${additions.length} additions, '
        '${removals.length} removals, ${updates.length} updates',
        tag: 'MetadataSyncCoordinator',
      );

      final affectedFolders = <String>{};
      await _metadataService.updateMetadataAtomically((latestMeta) async {
        // 1. Process Removals
        for (final rem in removals) {
          latestMeta.totalFiles = (latestMeta.totalFiles - 1).clamp(0, 999999);
          latestMeta.storageUsedMb = (latestMeta.storageUsedMb - rem.sizeMb)
              .clamp(0.0, double.infinity);
          latestMeta.recentFiles.removeWhere((f) => f.fileId == rem.fileId);

          final cat = _category(rem.mimeType);
          final catStat = latestMeta.categories[cat];
          if (catStat != null) {
            catStat.count = (catStat.count - 1).clamp(0, 999999);
            catStat.sizeMb =
                (catStat.sizeMb - rem.sizeMb).clamp(0.0, double.infinity);
          }

          final folderKey = rem.folderId ?? AppConstants.rootFolderPartitionId;
          affectedFolders.add(folderKey);
          await _partitionService.removeFileRefFromPartition(
            latestMeta,
            folderKey,
            rem.fileId,
          );

          if (rem.folderId != null) {
            for (final f in latestMeta.folders) {
              if (f.id == rem.folderId && f.itemCount > 0) f.itemCount--;
            }
          }
        }

        // 2. Process Updates (Moves / Renames)
        for (final upd in updates) {
          final newFolderId =
              upd.ref.folderId ?? AppConstants.rootFolderPartitionId;
          final prevFolderId = upd.folderChanged
              ? (upd.oldFolderId ?? AppConstants.rootFolderPartitionId)
              : (upd.oldFolderId ??
                  upd.ref.folderId ??
                  AppConstants.rootFolderPartitionId);

          if (prevFolderId != newFolderId) {
            affectedFolders.add(prevFolderId);
            await _partitionService.removeFileRefFromPartition(
              latestMeta,
              prevFolderId,
              upd.ref.fileId,
            );
            for (final f in latestMeta.folders) {
              if (f.id == prevFolderId && f.itemCount > 0) f.itemCount--;
              if (f.id == newFolderId) f.itemCount++;
            }
          }

          affectedFolders.add(newFolderId);
          await _partitionService.saveFileRefsToPartition(
            latestMeta,
            newFolderId,
            [upd.ref],
          );

          final idx = latestMeta.recentFiles
              .indexWhere((f) => f.fileId == upd.ref.fileId);
          if (idx != -1) {
            latestMeta.recentFiles[idx] = upd.ref;
          }
        }

        // 3. Process Additions
        final Map<String, List<FileRef>> partitionBatch = {};
        for (final fileData in additions) {
          latestMeta.totalFiles++;
          latestMeta.storageUsedMb += (fileData['size_mb'] as num).toDouble();

          final mimeType = fileData['mime_type'] as String? ?? '';
          final cat = _category(mimeType);
          final catStat = latestMeta.categories.putIfAbsent(
            cat,
            () => CategoryStat(count: 0, sizeMb: 0.0),
          );
          catStat.count++;
          catStat.sizeMb += (fileData['size_mb'] as num).toDouble();

          final metaFileId = fileData['metadata_file_id'] as String?;
          if (metaFileId != null && metaFileId.isNotEmpty) {
            final ref = FileRef(
              fileId: fileData['file_id'] as String,
              metaFileId: metaFileId,
              name: fileData['name'] as String,
              folderId: fileData['folder_id'] as String?,
              sizeMb: (fileData['size_mb'] as num?)?.toDouble(),
              mimeType: fileData['mime_type'] as String?,
              uploadedAt: fileData['uploaded_at'] as String?,
              chunkCount: fileData['chunk_count'] as int?,
              sha256: fileData['sha256'] as String?,
              metadataMessageId: fileData['metadata_message_id'] as int?,
              thumbnailFileId: fileData['thumbnail_file_id'] as String?,
            );

            final fId = ref.folderId ?? AppConstants.rootFolderPartitionId;
            partitionBatch.putIfAbsent(fId, () => []).add(ref);
            if (ref.folderId != null) {
              for (final f in latestMeta.folders) {
                if (f.id == ref.folderId) f.itemCount++;
              }
            }

            latestMeta.recentFiles
                .removeWhere((f) => f.fileId == fileData['file_id']);
            latestMeta.recentFiles.insert(0, ref);
          }
        }

        if (partitionBatch.isNotEmpty) {
          for (final entry in partitionBatch.entries) {
            affectedFolders.add(entry.key);
            await _partitionService.saveFileRefsToPartition(
              latestMeta,
              entry.key,
              entry.value,
            );
          }
        }

        if (latestMeta.recentFiles.length > 20) {
          latestMeta.recentFiles = latestMeta.recentFiles.take(20).toList();
        }
      });

      _retryDelay = null;
      AppLogger.i(
        'Coalesced metadata committed successfully (${affectedFolders.length} partitions updated)',
        tag: 'MetadataSyncCoordinator',
      );
    } catch (e) {
      _restorePending(additions, removals, updates);
      AppLogger.e('Failed to commit coalesced metadata: $e',
          tag: 'MetadataSyncCoordinator', error: e);
      rethrow;
    } finally {
      completer.complete();
    }
  }

  void _restorePending(
    List<Map<String, dynamic>> additions,
    List<_PendingRemoval> removals,
    List<_PendingUpdate> updates,
  ) {
    for (final addition in additions) {
      final id = addition['file_id'] as String?;
      if (id == null) continue;
      final pendingUpdate = _pendingUpdates.remove(id);
      if (_pendingRemovals.containsKey(id) ||
          _pendingAdditions.containsKey(id)) {
        continue;
      }
      final merged = Map<String, dynamic>.from(addition);
      if (pendingUpdate != null) {
        _mergeRefIntoAddition(merged, pendingUpdate.ref);
      }
      _pendingAdditions[id] = merged;
    }
    for (final removal in removals) {
      final id = removal.fileId;
      if (_pendingAdditions.containsKey(id) ||
          _pendingRemovals.containsKey(id) ||
          _pendingUpdates.containsKey(id)) {
        continue;
      }
      _pendingRemovals[id] = removal;
    }
    for (final update in updates) {
      final id = update.ref.fileId;
      if (_pendingAdditions.containsKey(id) ||
          _pendingRemovals.containsKey(id) ||
          _pendingUpdates.containsKey(id)) {
        continue;
      }
      _pendingUpdates[id] = update;
    }
  }

  void _mergeRefIntoAddition(
    Map<String, dynamic> addition,
    FileRef ref,
  ) {
    addition['name'] = ref.name;
    addition['folder_id'] = ref.folderId;
    addition['metadata_file_id'] = ref.metaFileId;
    if (ref.sizeMb != null) addition['size_mb'] = ref.sizeMb;
    if (ref.mimeType != null) addition['mime_type'] = ref.mimeType;
    if (ref.uploadedAt != null) addition['uploaded_at'] = ref.uploadedAt;
    if (ref.chunkCount != null) addition['chunk_count'] = ref.chunkCount;
    if (ref.sha256 != null) addition['sha256'] = ref.sha256;
    if (ref.metadataMessageId != null) {
      addition['metadata_message_id'] = ref.metadataMessageId;
    }
    if (ref.thumbnailFileId != null) {
      addition['thumbnail_file_id'] = ref.thumbnailFileId;
    }
  }

  /// Cancels any scheduled debounce timer and clears pending in-memory mutations.
  void cancel() {
    _debounceGeneration++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _retryDelay = null;
    _pendingAdditions.clear();
    _pendingRemovals.clear();
    _pendingUpdates.clear();
  }

  /// Disposes the coordinator and releases all timers.
  void dispose() {
    cancel();
  }

  static String _category(String mimeType) {
    if (mimeType.startsWith('image/')) return 'images';
    if (mimeType.startsWith('video/')) return 'videos';
    if (mimeType.startsWith('audio/')) return 'audio';
    final isDoc = mimeType == 'application/pdf' ||
        const ['document', 'text', 'sheet', 'presentation']
            .any(mimeType.contains);
    if (isDoc) return 'documents';
    final isArchive =
        const ['zip', 'compressed', 'tar', 'rar', '7z'].any(mimeType.contains);
    return isArchive ? 'archives' : 'others';
  }
}
