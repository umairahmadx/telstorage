/*
 * File: upload_service.dart
 * Description: Handles chunked and streaming uploads to Telegram, local thumbnail caching, and metadata indexing.
 */

import 'dart:convert';
import 'dart:typed_data';
import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import '../utils/app_mime_helper.dart';
import 'package:uuid/uuid.dart';
import 'package:hive/hive.dart';
import '../constants/app_constants.dart';
import '../models/chunk_info.dart';
import '../models/file_record.dart';
import '../models/pending_action.dart';
import '../utils/app_logger.dart';
import '../utils/connectivity.dart';
import '../utils/thumbnail_generator.dart';
import '../utils/thumbnail_helper_native.dart'
    if (dart.library.js_interop) '../utils/thumbnail_helper_web.dart';
import '../utils/file_reader_stub.dart'
    if (dart.library.io) '../utils/file_reader_native.dart';
import '../utils/raw_stream_chunker.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'chunk_resume_service.dart';
import 'hive_service.dart';
import 'metadata_service.dart';
import 'notification_service.dart';
import 'service_locator.dart';
import 'telegram_service.dart';
import 'transfer_concurrency_coordinator.dart';
import 'transfer_queue_service.dart';
import '../models/transfer_task.dart';
import '../errors/result.dart';
import '../events/domain_event_bus.dart';
import 'video_stream_server.dart';
import 'upload_dedupe.dart';
import 'upload_service_contract.dart';
import 'upload_batch_sync.dart';
import 'upload_cancel_cleanup.dart';
import 'upload_retry.dart';

/// Handles chunked and streaming uploads to Telegram with non-blocking hashing and STORE ZIP packaging.
class UploadService implements UploadServiceContract {
  final TelegramService _telegram;
  final MetadataService _metadata;
  final HiveService _hive;

  UploadService(this._telegram, this._metadata, this._hive);

  static const int _partSize = AppConstants.chunkSizeBytes; // 19 MB

  /// Posts a completed-upload notification with the shared actions.
  Future<void> _notifyComplete({
    required String title,
    required String body,
  }) =>
      NotificationService.instance.showCompletionNotification(
        title: title,
        body: body,
        payload: 'transfer_upload',
        actions: const [
          AndroidNotificationAction('view_uploads', 'View Uploads',
              showsUserInterface: true),
        ],
      );
  @override
  Future<Result<Map<String, dynamic>>> uploadFile(
    Uint8List? bytes,
    String name,
    String? folderId,
    Function(double progress, String status) onProgress, {
    String? filePath,
    int? fileLength,
    bool skipGlobalMetadataUpdate = false,
    bool suppressCompletionNotification = false,
    String? taskId,
    String? precomputedHash,
    Uint8List? precomputedThumbnailBytes,
    String? thumbnailExtension,
  }) async {
    if (!await Connectivity.hasConnection()) {
      return const Failure(
        NetworkFailure('Cannot upload: no internet connection.'),
      );
    }

    try {
      return await TransferConcurrencyCoordinator.instance.runGuarded(() async {
        String? transferId;
        String? fileHash, activeResumeKey;
        final uploadedMessageIds = <int>[];
        int? uploadedThumbnailMessageId;
        int? uploadedMetadataMessageId;
        try {
          AppLogger.d('Starting upload for: $name', tag: 'UploadService');
          final fileId = taskId ?? const Uuid().v4();
          transferId = fileId;
          final mimeType = AppMimeHelper.detectMimeType(name);
          final totalBytes = bytes?.length ??
              (fileLength != null && fileLength > 0 ? fileLength : null) ??
              (filePath != null
                  ? (await RawStreamChunker.hashFile(filePath)).fileSize
                  : null);
          if (totalBytes == null) {
            return const Failure(
                UnknownFailure('No data or file path provided for upload.'));
          }
          final sizeMb = totalBytes / 1048576;
          final queue = TransferQueueService.instance;
          final existingTask = queue.tasks
              .cast<TransferTask?>()
              .firstWhere((t) => t?.id == fileId, orElse: () => null);
          if (existingTask == null) {
            queue.addTask(TransferTask(
              id: fileId,
              name: name,
              type: TransferType.upload,
              sizeMb: sizeMb,
              addedAt: DateTime.now(),
              status: TransferStatus.preparing,
              currentStage: 'Preparing…',
            ));
          } else if (existingTask.status == TransferStatus.paused) {
            await waitForUploadResume(fileId);
          } else {
            queue.updateTask(fileId,
                status: TransferStatus.preparing, currentStage: 'Preparing…');
          }
          void internalOnProgress(double progress, String status) {
            final queue = TransferQueueService.instance;
            if (queue.isCancelled(fileId)) {
              throw Exception('Upload cancelled by user');
            }
            onProgress(progress, status);
            if (queue.isPaused(fileId)) return;
            queue.updateTask(
              fileId,
              progress: progress,
              currentStage: status,
              status: TransferStatus.uploading,
            );
          }

          AppLogger.d('Size: ${sizeMb.toStringAsFixed(2)} MB',
              tag: 'UploadService');
          // ── Step 1: SHA-256 (precomputed, fast-small, or inline streaming) ─────
          String hash;
          if (precomputedHash != null && precomputedHash.isNotEmpty) {
            hash = precomputedHash;
          } else if (totalBytes <= _partSize) {
            final payload = bytes ?? await readFileBytes(filePath!);
            hash = RawStreamChunker.hashBytesSync(payload).sha256;
          } else {
            hash = '';
          }
          fileHash = hash;
          // ── Step 1.2: Check for SHA-256 Deduplication ──────────────────────────
          final link = await UploadDeduplicator(_hive, _metadata).tryLink(
            fileId: fileId,
            name: name,
            folderId: folderId,
            hash: hash,
            sizeMb: sizeMb,
            mimeType: mimeType,
            skipGlobalMetadataUpdate: skipGlobalMetadataUpdate,
            onProgress: internalOnProgress,
          );
          if (link != null) {
            if (!suppressCompletionNotification) {
              await _notifyComplete(
                title: 'Instant Upload Complete',
                body: '$name linked instantly via deduplication.',
              );
            }
            return Success(link.fileMeta);
          }
          // ── Step 1.5: Generate and Upload Thumbnail ────────────────────────────
          final resumeKey = hash.isNotEmpty ? hash : 'up_${fileId}_$totalBytes';
          activeResumeKey = resumeKey;
          await waitForUploadResume(fileId);
          final resume = ChunkResumeService.instance;
          String? thumbnailFileId = resume.getCachedThumbnailFileId(resumeKey);
          int? thumbnailMessageId =
              resume.getCachedThumbnailMessageId(resumeKey);
          if (thumbnailFileId == null) {
            try {
              final Uint8List? thumbBytes;
              final String ext;
              if (precomputedThumbnailBytes != null) {
                thumbBytes = precomputedThumbnailBytes;
                ext = thumbnailExtension ?? 'jpg';
              } else {
                internalOnProgress(0.0, 'Generating thumbnail…');
                final gen = await ThumbnailGenerator.generate(
                  bytes: bytes,
                  filePath: filePath,
                  filename: name,
                  mimeType: mimeType,
                );
                thumbBytes = gen?.bytes;
                ext = gen?.extension ?? 'jpg';
              }
              if (thumbBytes != null) {
                try {
                  ServiceLocator.instance.thumbnailRepository
                      .addToMemoryCache(fileId, thumbBytes);
                  await ThumbnailHelper.cacheThumbnail(fileId, thumbBytes);
                } catch (_) {}

                internalOnProgress(0.0, 'Uploading thumbnail…');
                final thumbName = name.toLowerCase().endsWith('.$ext')
                    ? 'thumb_$name'
                    : 'thumb_$name.$ext';
                final thumbUpload = await _telegram.uploadBytesWithFileId(
                  thumbBytes,
                  thumbName,
                );
                thumbnailFileId = thumbUpload['file_id'] as String?;
                thumbnailMessageId = thumbUpload['message_id'] as int?;
                if (thumbnailFileId != null) {
                  await resume.saveThumbnailFileId(resumeKey, thumbnailFileId);
                }
                if (thumbnailMessageId != null) {
                  uploadedThumbnailMessageId = thumbnailMessageId;
                  await resume.saveThumbnailMessageId(
                      resumeKey, thumbnailMessageId);
                }
              }
            } catch (e) {
              AppLogger.e('Thumbnail upload step failed for $name: $e',
                  tag: 'UploadService');
            }
          }

          final chunkInfos = <ChunkInfo>[];

          if (totalBytes <= _partSize) {
            // ── Small file: upload directly ───────────────────────────────────────
            await waitForUploadResume(fileId);
            internalOnProgress(0.0, 'Uploading "$name"…');
            AppLogger.d('Small file — uploading directly',
                tag: 'UploadService');

            final uploadPayload = bytes ?? await readFileBytes(filePath!);
            final result = await retryUpload(
              () => _telegram.uploadBytesWithFileId(
                uploadPayload,
                name,
                onSendProgress: (sent, total) {
                  if (total > 0) {
                    final p = (sent / total).clamp(0.0, 1.0) * 0.90;
                    internalOnProgress(p, 'Uploading "$name"…');
                  }
                },
              ),
            );
            final messageId = result['message_id'] as int;
            uploadedMessageIds.add(messageId);
            chunkInfos.add(ChunkInfo(
              index: 1,
              messageId: messageId,
              fileId: result['file_id'] as String,
              sizeMb: sizeMb,
              partName: name,
            ));
          } else {
            // ── Large file: Raw Partitioning → split → upload parts ──────────────
            internalOnProgress(0.0, 'Preparing file…');
            AppLogger.d('Large file — streaming in raw partition parts',
                tag: 'UploadService');

            final chunker = await RawStreamChunker.create(
              filename: name,
              fileSize: totalBytes,
              bytes: bytes,
              filePath: filePath,
              chunkSize: _partSize,
            );
            final totalParts = chunker.partCount;
            final totalUploadBytes = totalBytes;

            AppLogger.d(
                'File size: ${(totalBytes / 1048576).toStringAsFixed(2)} MB, $totalParts part(s)',
                tag: 'UploadService');

            final existingChunks =
                ChunkResumeService.instance.getUploadedChunks(resumeKey);
            var uploadedBytesBefore = 0;
            final shaSink = AccumulatorSink<Digest>();
            // Projected FastStart bytes differ from the source-file hash.
            final shaInput = hash.isEmpty || chunker.isFastStartProjected
                ? sha256.startChunkedConversion(shaSink)
                : null;
            for (var i = 0; i < totalParts; i++) {
              final chunkIndex = i + 1;
              await waitForUploadResume(fileId);
              final partName = chunker.getPartName(chunkIndex);

              final cachedChunk = existingChunks[chunkIndex];
              if (cachedChunk != null) {
                AppLogger.d(
                    'Resuming already-uploaded part $chunkIndex/$totalParts: "$partName"',
                    tag: 'UploadService');
                chunkInfos.add(cachedChunk);
                uploadedBytesBefore += (cachedChunk.sizeMb * 1048576).round();
                if (shaInput != null) {
                  final partBytes = await chunker.readPart(chunkIndex);
                  shaInput.add(partBytes);
                }
                final p =
                    (uploadedBytesBefore / totalUploadBytes).clamp(0.0, 1.0) *
                        0.90;
                internalOnProgress(p, 'Resumed part $chunkIndex/$totalParts…');
                continue;
              }

              final partBytes = await chunker.readPart(chunkIndex);
              if (shaInput != null) {
                shaInput.add(partBytes);
              }
              final currentOffset = uploadedBytesBefore;
              AppLogger.d(
                  'Part $chunkIndex/$totalParts: "$partName" (${(partBytes.length / 1048576).toStringAsFixed(2)} MB)',
                  tag: 'UploadService');

              final result = await retryUpload(
                () => _telegram.uploadBytesWithFileId(
                  partBytes,
                  partName,
                  onSendProgress: (sent, total) {
                    final cur = currentOffset + sent;
                    final p = (cur / totalUploadBytes).clamp(0.0, 1.0) * 0.90;
                    internalOnProgress(
                        p, 'Uploading part $chunkIndex/$totalParts…');
                  },
                ),
              );
              uploadedBytesBefore += partBytes.length;

              final messageId = result['message_id'] as int;
              uploadedMessageIds.add(messageId);
              final chunkInfo = ChunkInfo(
                index: chunkIndex,
                messageId: messageId,
                fileId: result['file_id'] as String,
                sizeMb: partBytes.length / 1048576,
                partName: partName,
              );
              chunkInfos.add(chunkInfo);
              await ChunkResumeService.instance
                  .saveUploadedChunk(resumeKey, chunkIndex, chunkInfo);
            }

            if (shaInput != null) {
              shaInput.close();
              hash = shaSink.events.single.toString();
              fileHash = hash;
            }
          }

          await waitForUploadResume(fileId);
          // ── Step 3: Upload per-file metadata JSON ─────────────────────────────
          internalOnProgress(0.92, 'Saving file index…');
          final fileMeta = <String, dynamic>{
            'file_id': fileId,
            'name': name,
            'folder_id': folderId,
            'sha256': hash,
            'size_mb': sizeMb,
            'mime_type': mimeType,
            'chunk_count': chunkInfos.length,
            'chunks': chunkInfos.map((c) => c.toJson()).toList(),
            'uploaded_at': DateTime.now().toIso8601String(),
            if (thumbnailFileId != null) 'thumbnail_file_id': thumbnailFileId,
            if (thumbnailMessageId != null)
              'thumbnail_message_id': thumbnailMessageId,
          };

          final metaBytes =
              Uint8List.fromList(utf8.encode(jsonEncode(fileMeta)));
          final metaResult = await retryUpload(
            () => _telegram.uploadBytesWithFileId(metaBytes, '$fileId.json'),
          );
          final metaMessageId = metaResult['message_id'] as int;
          uploadedMetadataMessageId = metaMessageId;
          fileMeta['metadata_message_id'] = metaMessageId;
          fileMeta['metadata_file_id'] = metaResult['file_id'] as String;
          await waitForUploadResume(fileId);

          // ── Step 4: Save to local Hive + batch or single metadata update ──────
          internalOnProgress(0.96, 'Updating storage index…');
          final savedFile = FileRecord.fromMap(fileMeta);
          await _hive.saveFile(savedFile);
          DomainEventBus.instance.fire(FileUploadedEvent(savedFile));
          if (savedFile.isVideo) {
            final cMap = {for (final c in chunkInfos) c.index: c};
            try {
              VideoStreamServer.instance.seedMetadata(fileId, cMap);
            } catch (_) {}
          }

          // Clean up cached chunk and thumbnail references upon successful commit
          await ChunkResumeService.instance.clearFileCache(resumeKey);
          if (hash.isNotEmpty && hash != resumeKey) {
            await ChunkResumeService.instance.clearFileCache(hash);
          }

          if (!skipGlobalMetadataUpdate) {
            try {
              final appMeta = await _metadata.fetch();
              await _metadata.addFile(appMeta, fileMeta);
            } catch (e) {
              AppLogger.w(
                  'Direct metadata update failed ($e), enqueuing background sync',
                  tag: 'UploadService');
              final pending = PendingAction(
                id: const Uuid().v4(),
                actionType: AppConstants.actionAddFileMeta,
                payload: {'fileMeta': fileMeta},
                timestamp: DateTime.now(),
              );
              if (Hive.isBoxOpen(AppConstants.pendingActionsBox)) {
                await Hive.box<PendingAction>(AppConstants.pendingActionsBox)
                    .put(pending.id, pending);
                ServiceLocator.instance.syncQueue.processQueue();
              }
            }
          }

          onProgress(1.0, 'Upload complete!');
          TransferQueueService.instance.updateTask(fileId,
              progress: 1.0,
              currentStage: 'Upload complete!',
              status: TransferStatus.completed);
          AppLogger.i('Upload complete: $name', tag: 'UploadService');

          if (!suppressCompletionNotification) {
            await _notifyComplete(
              title: 'Upload Complete',
              body: '$name has been successfully uploaded.',
            );
          }

          return Success(fileMeta);
        } catch (e, st) {
          final wasCancelled = transferId != null &&
              TransferQueueService.instance.isCancelled(transferId);
          if (wasCancelled) {
            await cleanupCancelledUpload(
              telegram: _telegram,
              messageIds: [
                if (uploadedThumbnailMessageId != null)
                  uploadedThumbnailMessageId,
                ...uploadedMessageIds,
                if (uploadedMetadataMessageId != null)
                  uploadedMetadataMessageId,
              ],
              activeResumeKey: activeResumeKey,
              fileHash: fileHash,
            );
          }
          if (transferId != null) {
            TransferQueueService.instance.updateTask(transferId,
                status: wasCancelled
                    ? TransferStatus.cancelled
                    : TransferStatus.failed,
                error: wasCancelled ? null : e.toString());
          }
          AppLogger.e('Upload failed: $e',
              tag: 'UploadService', error: e, stackTrace: st);
          if (wasCancelled) return const Failure(CancelledFailure());
          if (e is OfflineException ||
              e.toString().contains('OfflineException')) {
            return Failure(NetworkFailure(e.toString(), e));
          }
          return Failure(UnknownFailure('Upload failed: $e', e));
        }
      });
    } catch (e, st) {
      AppLogger.e('Upload could not start: $e',
          tag: 'UploadService', error: e, stackTrace: st);
      return Failure(UnknownFailure('Upload failed: $e', e));
    }
  }

  /// Slices byte array into zero-copy subviews of [partSize].
  static List<Uint8List> splitBytesZeroCopy(Uint8List bytes, int partSize) {
    return [
      for (var i = 0; i < bytes.length; i += partSize)
        Uint8List.sublistView(bytes, i,
            (i + partSize < bytes.length) ? i + partSize : bytes.length)
    ];
  }

  /// Batch update global metadata in 1 single API call for multi-file uploads.
  Future<void> commitUploadBatch(List<Map<String, dynamic>> filesDataList) =>
      commitUploadBatchWithFallback(_metadata, filesDataList);
}
