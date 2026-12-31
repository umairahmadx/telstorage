/*
 * File: storage_reconciler.dart
 * Description: Service for auditing and purging orphaned Telegram files, leftover chunks, and reconciling remote partitions.
 */

import 'dart:convert';
import 'package:hive/hive.dart';
import '../constants/app_constants.dart';
import '../models/app_metadata.dart';
import '../models/pending_action.dart';
import '../utils/app_logger.dart';
import '../utils/connectivity.dart';
import 'hive_service.dart';
import 'metadata_service.dart';
import 'telegram_service.dart';

/// Summary report returned after completing storage reconciliation.
class ReconciliationReport {
  final int orphanedFilesCleaned;
  final int chunksDeleted;
  final double spaceFreedMb;
  final int partitionsCleaned;
  final List<String> cleanedFileNames;

  const ReconciliationReport({
    required this.orphanedFilesCleaned,
    required this.chunksDeleted,
    required this.spaceFreedMb,
    required this.partitionsCleaned,
    this.cleanedFileNames = const [],
  });

  bool get hasCleaned =>
      orphanedFilesCleaned > 0 || chunksDeleted > 0 || partitionsCleaned > 0;
}

/// Service auditing remote Telegram partitions against local Hive data and purging leftovers.
class StorageReconciler {
  final MetadataService _metadata;
  final TelegramService _telegram;
  final HiveService _hive;

  StorageReconciler(this._metadata, this._telegram, this._hive);

  /// Audits all remote partitions and bulk-purges orphaned files, chunk messages, and empty partitions.
  Future<ReconciliationReport> reconcileAndCleanRemoteStorage({
    Function(double progress, String status)? onProgress,
  }) async {
    if (!await Connectivity.hasConnection()) {
      throw OfflineException('Cannot reconcile storage: device is offline.');
    }

    int orphanedFilesCleaned = 0;
    int chunksDeleted = 0;
    double spaceFreedMb = 0.0;
    int partitionsCleaned = 0;
    final List<String> cleanedFileNames = [];
    final Set<int> messageIdsToPurge = {};

    try {
      onProgress?.call(0.05, 'Scanning remote storage index...');
      AppLogger.i('Beginning remote storage audit and reconciliation...',
          tag: 'StorageReconciler');

      await _metadata.updateMetadataAtomically((appMeta) async {
        final localFiles = _hive.allFiles;
        final localFileIds = localFiles.map((f) => f.fileId).toSet();
        final localFolderIds = _hive.allFolders.map((f) => f.id).toSet();
        final protectedMetadataMessageIds = <int>{};
        final protectedMetaFileIds = <String>{};
        final protectedContentHashes = <String>{};
        for (final file in localFiles) {
          if (file.metadataMessageId > 0) {
            protectedMetadataMessageIds.add(file.metadataMessageId);
          }
          final metaFileId = file.metadataFileId;
          if (metaFileId != null && metaFileId.isNotEmpty) {
            protectedMetaFileIds.add(metaFileId);
          }
          if (file.sha256Hash.isNotEmpty) {
            protectedContentHashes.add(file.sha256Hash);
          }
        }

        // Read protected files from pending actions
        final Set<String> protectedFileIds = {};
        final Set<String> protectedFolderIds = {};
        try {
          if (Hive.isBoxOpen(AppConstants.pendingActionsBox)) {
            final pendingBox =
                Hive.box<PendingAction>(AppConstants.pendingActionsBox);
            for (final action in pendingBox.values) {
              final p = action.payload;
              if (p['fileId'] != null) {
                protectedFileIds.add(p['fileId'].toString());
              }
              if (p['folderId'] != null) {
                protectedFolderIds.add(p['folderId'].toString());
              }
              if (p['id'] != null) {
                protectedFolderIds.add(p['id'].toString());
              }
              if (p['folderIds'] is List) {
                for (final id in p['folderIds'] as List) {
                  protectedFolderIds.add(id.toString());
                }
              }
              if (p['fileSnapshots'] is List) {
                for (final snap in p['fileSnapshots'] as List) {
                  if (snap is Map && snap['fileId'] != null) {
                    protectedFileIds.add(snap['fileId'].toString());
                  }
                }
              }
              if (p['newFileId'] != null) {
                protectedFileIds.add(p['newFileId'].toString());
              }
              if (p['fileMeta'] is Map && p['fileMeta']['file_id'] != null) {
                protectedFileIds.add(p['fileMeta']['file_id'].toString());
              }
            }
          }
        } catch (e) {
          AppLogger.w('Could not read pending actions: $e',
              tag: 'StorageReconciler', error: e);
        }

        final partitionIds = <String>{
          AppConstants.rootFolderPartitionId,
          ...appMeta.folderPartitionsMap.keys,
        };

        int scannedPartitions = 0;
        final totalPartitions = partitionIds.length;

        for (final pId in partitionIds) {
          scannedPartitions++;
          final progressFraction =
              0.1 + (0.5 * (scannedPartitions / totalPartitions));
          onProgress?.call(progressFraction,
              'Auditing partition $pId ($scannedPartitions/$totalPartitions)...');

          final partition = await _metadata.fetchFolderPartition(pId);
          if (partition == null) continue;

          final survivingFiles = <FileRef>[];
          final isOrphanFolder = pId != AppConstants.rootFolderPartitionId &&
              !localFolderIds.contains(pId) &&
              !protectedFolderIds.contains(pId);
          // Mark orphan partitions modified even when they are empty so their
          // remote message and catalog entry are purged, not left behind.
          bool partitionModified = isOrphanFolder;

          for (final ref in partition.files) {
            final isOrphanFile = isOrphanFolder ||
                (!localFileIds.contains(ref.fileId) &&
                    !protectedFileIds.contains(ref.fileId));

            if (isOrphanFile) {
              final orphanSizeMb = ref.sizeMb ?? 0.0;
              final metadataProtected = (ref.metadataMessageId != null &&
                      protectedMetadataMessageIds
                          .contains(ref.metadataMessageId)) ||
                  protectedMetaFileIds.contains(ref.metaFileId);
              final contentProtected = metadataProtected ||
                  (ref.sha256 != null &&
                      ref.sha256!.isNotEmpty &&
                      protectedContentHashes.contains(ref.sha256));

              final chunkIdsToPurge = <int>[];
              var purgedChunkCount = 0;

              // Attempt to retrieve chunks before touching the orphan ref.
              if (!metadataProtected && ref.metaFileId.isNotEmpty) {
                try {
                  final bytes =
                      await _telegram.downloadByFileId(ref.metaFileId);
                  final metaJson =
                      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
                  final metaHash = metaJson['sha256'] as String?;
                  final sharedContent = contentProtected ||
                      (metaHash != null &&
                          protectedContentHashes.contains(metaHash));
                  if (!sharedContent) {
                    final chunks = metaJson['chunks'] as List? ?? [];
                    for (final chunk in chunks) {
                      if (chunk is Map) {
                        final cId = chunk['message_id'];
                        if (cId is int && cId > 0) {
                          chunkIdsToPurge.add(cId);
                          purgedChunkCount++;
                        }
                      }
                    }
                    final thumbMsgId = metaJson['thumbnail_message_id'];
                    if (thumbMsgId is int && thumbMsgId > 0) {
                      chunkIdsToPurge.add(thumbMsgId);
                    }
                  }
                } catch (e) {
                  AppLogger.w(
                    'Could not fetch chunk metadata for orphan ${ref.fileId}; keeping it for retry: $e',
                    tag: 'StorageReconciler',
                    error: e,
                  );
                  survivingFiles.add(ref);
                  continue;
                }
              }

              orphanedFilesCleaned++;
              spaceFreedMb += orphanSizeMb;
              cleanedFileNames.add(ref.name);
              partitionModified = true;
              final catStat = appMeta.categories[_category(ref.mimeType ?? '')];
              if (catStat != null) {
                catStat.count = (catStat.count - 1).clamp(0, 10000000);
                catStat.sizeMb =
                    (catStat.sizeMb - orphanSizeMb).clamp(0.0, 10000000.0);
              }
              messageIdsToPurge.addAll(chunkIdsToPurge);
              chunksDeleted += purgedChunkCount;
              if (!metadataProtected &&
                  ref.metadataMessageId != null &&
                  ref.metadataMessageId! > 0) {
                messageIdsToPurge.add(ref.metadataMessageId!);
              }
            } else {
              survivingFiles.add(ref);
            }
          }

          if (partitionModified) {
            partitionsCleaned++;
            if (survivingFiles.isEmpty &&
                pId != AppConstants.rootFolderPartitionId) {
              if (partition.messageId > 0) {
                messageIdsToPurge.add(partition.messageId);
              }
              appMeta.folderPartitionsMap.remove(pId);
              await _hive.removeFolderPartitionMessageId(pId);
            } else {
              await _metadata.updatePartitionFiles(
                  appMeta, pId, survivingFiles);
            }
          }
        }

        // Bulk purge messages from Telegram
        if (messageIdsToPurge.isNotEmpty) {
          onProgress?.call(0.75,
              'Purging ${messageIdsToPurge.length} leftover messages from Telegram...');
          AppLogger.i(
            'Executing bulk purge of ${messageIdsToPurge.length} Telegram messages',
            tag: 'StorageReconciler',
          );
          await _telegram.deleteMessages(messageIdsToPurge.toList());
        }

        // Compact and save updated AppMetadata
        onProgress?.call(0.9, 'Updating remote catalog...');
        appMeta.totalFiles =
            (appMeta.totalFiles - orphanedFilesCleaned).clamp(0, 10000000);
        appMeta.storageUsedMb =
            (appMeta.storageUsedMb - spaceFreedMb).clamp(0.0, 10000000.0);
        appMeta.recentFiles.removeWhere((f) =>
            !localFileIds.contains(f.fileId) &&
            !protectedFileIds.contains(f.fileId));
        appMeta.folders.removeWhere((f) =>
            !localFolderIds.contains(f.id) &&
            !protectedFolderIds.contains(f.id));
      });

      onProgress?.call(1.0, 'Storage reconciliation complete!');
      final report = ReconciliationReport(
        orphanedFilesCleaned: orphanedFilesCleaned,
        chunksDeleted: chunksDeleted,
        spaceFreedMb: spaceFreedMb,
        partitionsCleaned: partitionsCleaned,
        cleanedFileNames: cleanedFileNames,
      );

      AppLogger.i(
        'Reconciliation finished: ${report.orphanedFilesCleaned} files cleaned, ${report.chunksDeleted} chunks purged, ${report.spaceFreedMb.toStringAsFixed(1)} MB freed',
        tag: 'StorageReconciler',
      );

      return report;
    } catch (e, stackTrace) {
      AppLogger.e(
        'Storage reconciliation failed: $e',
        tag: 'StorageReconciler',
        error: e,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  /// Resolves the canonical metadata category bucket for [mimeType].
  String _category(String mimeType) {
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
