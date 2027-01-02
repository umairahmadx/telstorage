/*
 * File: upload_dedupe.dart
 * Description: Instant deduplication for uploads — when an identical file
 * (same SHA-256 and size) is already stored, the new entry links to the
 * existing Telegram chunks instead of re-uploading. Extracted from
 * UploadService to keep that service within the 500-line limit.
 */

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/events/domain_event_bus.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/utils/app_logger.dart';

/// Result of a successful dedupe link, or null when no duplicate exists.
class DedupeLink {
  /// Metadata map of the newly linked file entry.
  final Map<String, dynamic> fileMeta;

  /// Saved local record for the linked entry.
  final FileRecord savedFile;

  /// Constructs a DedupeLink.
  const DedupeLink({required this.fileMeta, required this.savedFile});
}

/// Finds and links a duplicate upload to an existing stored copy.
///
/// A match requires the same SHA-256 hash, a size within 0.01 MB, and an
/// existing metadata file id (so the remote chunks are still resolvable).
class UploadDeduplicator {
  /// Local file index used to find an existing copy.
  final HiveService _hive;

  /// Metadata service used for the optional global index update.
  final MetadataService _metadata;

  /// Constructs the deduplicator.
  UploadDeduplicator(this._hive, this._metadata);

  /// Links [name] to an existing identical copy when one exists.
  ///
  /// Returns null when there is no duplicate; the caller then performs a real
  /// upload. On success the new record is saved, an upload event fired, and
  /// the optional global metadata index updated before returning.
  Future<DedupeLink?> tryLink({
    required String fileId,
    required String name,
    required String? folderId,
    required String hash,
    required double sizeMb,
    required String mimeType,
    required bool skipGlobalMetadataUpdate,
    required void Function(double progress, String status) onProgress,
  }) async {
    if (hash.isEmpty) return null;
    final existingFile = _hive.allFiles.firstWhere(
      (f) =>
          f.sha256Hash == hash &&
          (f.sizeMb - sizeMb).abs() < 0.01 &&
          (f.metadataFileId?.trim().isNotEmpty ?? false),
      orElse: () => FileRecord.empty(),
    );
    if (existingFile.fileId.isEmpty) return null;
    final metadataFileId = existingFile.metadataFileId!.trim();

    AppLogger.i(
        'Duplicate file hash detected for $name — linking existing remote chunks instantly!',
        tag: 'UploadService');
    onProgress(0.90, 'Instant deduplication copy…');

    final fileMeta = <String, dynamic>{
      'file_id': fileId,
      'name': name,
      'folder_id': folderId,
      'sha256': hash,
      'size_mb': sizeMb,
      'mime_type': mimeType,
      'chunk_count': existingFile.chunkCount,
      'uploaded_at': DateTime.now().toIso8601String(),
      'metadata_message_id': existingFile.metadataMessageId,
      'metadata_file_id': metadataFileId,
      if (existingFile.thumbnailFileId != null)
        'thumbnail_file_id': existingFile.thumbnailFileId,
    };

    final savedFile = FileRecord.fromMap(fileMeta);
    await _hive.saveFile(savedFile);
    DomainEventBus.instance.fire(FileUploadedEvent(savedFile));

    if (!skipGlobalMetadataUpdate) {
      try {
        final appMeta = await _metadata.fetch();
        await _metadata.addFile(appMeta, fileMeta);
      } catch (e) {
        AppLogger.w(
          'Dedupe metadata update failed ($e), enqueuing background sync',
          tag: 'UploadService',
        );
        final pending = PendingAction(
          id: const Uuid().v4(),
          actionType: AppConstants.actionAddFileMeta,
          payload: {'fileMeta': fileMeta},
          timestamp: DateTime.now(),
        );
        if (Hive.isBoxOpen(AppConstants.pendingActionsBox)) {
          await Hive.box<PendingAction>(AppConstants.pendingActionsBox)
              .put(pending.id, pending);
          if (ServiceLocator.instance.isInitialized) {
            ServiceLocator.instance.syncQueue.processQueue();
          }
        }
      }
    }

    onProgress(1.0, 'Upload complete (Instant Deduplication)!');
    TransferQueueService.instance.updateTask(
      fileId,
      status: TransferStatus.completed,
      progress: 1.0,
      currentStage: 'Upload complete (Instant Deduplication)!',
    );

    return DedupeLink(fileMeta: fileMeta, savedFile: savedFile);
  }
}
