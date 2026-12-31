/*
 * File: web_share_queue_service.dart
 * Description: Component and logic definition for web_share_queue_service.dart in TelStorage.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../constants/app_constants.dart';
import '../models/file_record.dart';
import '../models/folder_record.dart';
import '../models/web_share_job.dart';
import '../utils/app_logger.dart';
import '../utils/connectivity.dart';
import '../utils/file_reader_stub.dart'
    if (dart.library.io) '../utils/file_reader_native.dart';
import 'download_service_contract.dart';
import 'folder_traversal_service.dart';
import 'notification_service.dart';
import 'transfer_queue_service.dart';
import '../models/transfer_task.dart';
import 'web_share_api_client.dart';
import 'service_locator.dart';
import '../events/domain_event_bus.dart';
import 'web_share_settings_service.dart';
import 'web_share_folder_uploader.dart';

class WebShareQueueService {
  final DownloadServiceContract _downloadService;
  final String _boxName;
  final WebShareApiClient _apiClient;
  bool _isProcessing = false;
  WebShareQueueService(this._downloadService, this._boxName,
      {WebShareApiClient? apiClient})
      : _apiClient = apiClient ?? WebShareApiClient();
  Box get _box => Hive.box(_boxName);
  ValueListenable<Box> get listenable => _box.listenable();
  List<WebShareJob> get allShares {
    return _box.values
        .map((v) => WebShareJob.fromMap(Map<dynamic, dynamic>.from(v)))
        .toList()
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  }

  /// Completed, unexpired share jobs with a usable public URL.
  List<WebShareJob> get activeCompleteShares =>
      allShares.activeComplete(DateTime.now()).toList();

  /// Returns the current web share job for [fileId], including in-progress
  /// and failed jobs. Completed jobs without a URL or past expiry are hidden.
  WebShareJob? getActiveShare(String fileId) {
    final raw = _box.get(fileId);
    if (raw == null) return null;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(raw));
    if (job.isComplete && (job.shareUrl == null || job.shareUrl!.isEmpty)) {
      return null;
    }

    if (job.isExpiredAt(DateTime.now())) return null;
    return job;
  }

  /// Enqueue a folder to be zipped and shared publicly on storage.to
  Future<void> enqueueFolderShare(
    FolderRecord folder, {
    String? password,
    int? maxDownloads,
    int? expiryDays,
    String? vanitySlug,
  }) async {
    final cleanFolderName = FolderTraversalService.sanitizeSegment(folder.name);
    final zipName = '$cleanFolderName.zip';
    final allFolders =
        Hive.box<FolderRecord>(AppConstants.foldersBox).values.toList();
    final allFiles =
        Hive.box<FileRecord>(AppConstants.filesBox).values.toList();
    final items = FolderTraversalService.resolveDescendants(
      targetFolderId: folder.id,
      allFolders: allFolders,
      allFiles: allFiles,
    );
    final stats = FolderTraversalService.calculateStats(items);
    final syntheticFile = FileRecord(
      fileId: folder.id,
      name: zipName,
      mimeType: 'application/zip',
      sizeMb: stats.totalSizeMb,
      metadataMessageId: 0,
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: '',
    );
    await enqueueShare(
      syntheticFile,
      password: password,
      maxDownloads: maxDownloads,
      expiryDays: expiryDays,
      vanitySlug: vanitySlug,
    );
  }

  /// Enqueue a file to be shared publicly on storage.to
  Future<void> enqueueShare(
    FileRecord file, {
    String? password,
    int? maxDownloads,
    int? expiryDays,
    String? vanitySlug,
  }) async {
    WebShareJob? job;
    final existingMap = _box.get(file.fileId);
    if (existingMap != null) {
      final existing = WebShareJob.fromMap(
        Map<dynamic, dynamic>.from(existingMap),
      );
      final activeComplete = existing.isComplete &&
          (existing.shareUrl?.isNotEmpty ?? false) &&
          !existing.isExpiredAt(DateTime.now());
      if (activeComplete) {
        AppLogger.i(
          'Web share already completed for: ${file.name}',
          tag: 'WebShareQueue',
        );
        if (password != null) await setPassword(file.fileId, password);
        if (maxDownloads != null) {
          await setMaxDownloads(file.fileId, maxDownloads);
        }
        if (expiryDays != null) await setExpiry(file.fileId, expiryDays);
        if (vanitySlug != null) {
          await setVanitySlug(file.fileId, vanitySlug);
        }
        return;
      }
      if (!existing.isComplete &&
          (existing.isQueued ||
              existing.isDownloading ||
              existing.isUploading)) {
        final updated = existing.copyWith(
          password: password,
          maxDownloads: maxDownloads,
          expiryDays: expiryDays,
          vanitySlug: vanitySlug,
        );
        await _box.put(file.fileId, updated.toMap());
        return;
      }
    }
    job ??= WebShareJob(
      fileId: file.fileId,
      name: file.name,
      mimeType: file.mimeType,
      sizeMb: file.sizeMb,
      progress: 0.0,
      status: 'queued',
      addedAt: DateTime.now(),
      password: password,
      maxDownloads: maxDownloads,
      expiryDays: expiryDays,
      vanitySlug: vanitySlug,
    );
    await _box.put(file.fileId, job.toMap());
    TransferQueueService.instance.addTask(
      TransferTask(
        id: file.fileId,
        name: file.name,
        type: TransferType.share,
        sizeMb: file.sizeMb,
        addedAt: DateTime.now(),
        status: TransferStatus.pending,
        currentStage: 'Preparing share…',
      ),
    );
    unawaited(_processQueue());
  }

  /// Restarts incomplete share jobs after a relaunch.
  Future<void> resumePendingShares() async {
    for (final job in allShares) {
      if (job.status == 'downloading' || job.status == 'uploading') {
        await _box.put(
          job.fileId,
          job
              .copyWith(status: 'queued', progress: 0.0, clearError: true)
              .toMap(),
        );
      }
    }
    unawaited(_processQueue());
  }

  Future<void> _processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;

    try {
      while (true) {
        final shares = allShares;
        final nextJob = shares.cast<WebShareJob?>().firstWhere(
              (j) => j != null && j.status == 'queued',
              orElse: () => null,
            );

        if (nextJob == null) break;

        if (TransferQueueService.instance.isCancelled(nextJob.fileId)) {
          await saveWebShareJobIfPresent(
              _box, nextJob.copyWith(status: 'cancelled'));
          continue;
        }
        await _runJob(nextJob);
      }
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _runJob(WebShareJob job) async {
    AppLogger.i('Starting share job for: ${job.name}', tag: 'WebShareQueue');
    WebShareJob current = job;

    try {
      if (!await Connectivity.hasConnection()) {
        throw Exception('No internet connection');
      }

      final visitorToken = await _apiClient.getOrCreateVisitorToken();
      Map<String, dynamic> uploadResult;

      // Check if job targets a folder
      final folderRecord =
          Hive.box<FolderRecord>(AppConstants.foldersBox).get(current.fileId);

      if (folderRecord != null) {
        final allFolders =
            Hive.box<FolderRecord>(AppConstants.foldersBox).values.toList();
        final allFiles =
            Hive.box<FileRecord>(AppConstants.filesBox).values.toList();
        final items = FolderTraversalService.resolveDescendants(
          targetFolderId: folderRecord.id,
          allFolders: allFolders,
          allFiles: allFiles,
        );
        if (items.isEmpty) {
          throw Exception('Folder contains no files to share');
        }
        current = current.copyWith(status: 'downloading', progress: 0.0);
        await saveWebShareJobIfPresent(_box, current);
        TransferQueueService.instance.updateTask(current.fileId,
            status: TransferStatus.downloading,
            progress: 0.0,
            currentStage: 'Preparing folder files…');
        uploadResult = await uploadFolderShare(
          folder: folderRecord,
          items: items,
          downloadService: _downloadService,
          apiClient: _apiClient,
          transferId: current.fileId,
          filename: current.name,
          visitorToken: visitorToken,
          onProgress: (p, stage) async {
            final uploading = stage.startsWith('Uploading');
            current = current.copyWith(
                progress: p, status: uploading ? 'uploading' : current.status);
            await saveWebShareJobIfPresent(_box, current);
            final paused =
                TransferQueueService.instance.isPaused(current.fileId);
            TransferQueueService.instance.updateTask(
              current.fileId,
              status: uploading && !paused ? TransferStatus.sharing : null,
              progress: current.progress,
              currentStage: stage,
            );
          },
        );
      } else {
        // ── Single File Path: Download and Upload ─────────────────────────
        current = current.copyWith(status: 'downloading', progress: 0.0);
        await saveWebShareJobIfPresent(_box, current);
        TransferQueueService.instance.updateTask(current.fileId,
            status: TransferStatus.downloading,
            progress: 0.0,
            currentStage: 'Downloading from Cloud…');
        final fileRecord = FileRecord(
          fileId: current.fileId,
          name: current.name,
          mimeType: current.mimeType,
          sizeMb: current.sizeMb,
          metadataMessageId: 0,
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: '',
        );
        final localCachedFile =
            Hive.box<FileRecord>(AppConstants.filesBox).get(current.fileId);
        if (localCachedFile != null) {
          fileRecord.metadataFileId = localCachedFile.metadataFileId;
          fileRecord.metadataMessageId = localCachedFile.metadataMessageId;
        }
        final bytes = await _downloadService.downloadFile(fileRecord, (
          progress,
          status,
        ) async {
          current = current.copyWith(progress: progress * 0.40);
          await saveWebShareJobIfPresent(_box, current);
          TransferQueueService.instance.updateTask(
            current.fileId,
            progress: current.progress,
            currentStage: 'Downloading… ${(progress * 100).toInt()}%',
          );
        });
        current = current.copyWith(status: 'uploading', progress: 0.40);
        await saveWebShareJobIfPresent(_box, current);
        final paused = TransferQueueService.instance.isPaused(current.fileId);
        TransferQueueService.instance.updateTask(
          current.fileId,
          status: paused ? null : TransferStatus.sharing,
          progress: 0.40,
          currentStage: 'Uploading to Web…',
        );

        uploadResult = await _apiClient.uploadToStorageTo(
          bytes: bytes,
          transferId: current.fileId,
          filename: current.name,
          mimeType: current.mimeType,
          visitorToken: visitorToken,
          onProgress: (pct) async {
            current = current.copyWith(progress: 0.40 + pct * 0.55);
            await saveWebShareJobIfPresent(_box, current);
            TransferQueueService.instance.updateTask(
              current.fileId,
              progress: current.progress,
              currentStage: 'Uploading… ${(pct * 100).toInt()}%',
            );
          },
        );
      }

      // Persist remote ids first so settings resolve the owner token.
      current = current.copyWith(
        shareUrl: uploadResult['share_url'] as String,
        ownerToken: uploadResult['owner_token'] as String,
        storageToId: uploadResult['id'] as String,
      );
      if (TransferQueueService.instance.isCancelled(current.fileId)) {
        throw Exception('Share cancelled by user');
      }
      await saveWebShareJobIfPresent(_box, current);
      TransferQueueService.instance.updateTask(
        current.fileId,
        currentStage: 'Applying share settings…',
      );
      // ── Step 3: Apply Security & Vanity Settings ──────────────────────────
      if (current.password != null) {
        await setPassword(current.fileId, current.password!);
      }
      if (current.maxDownloads != null) {
        await setMaxDownloads(current.fileId, current.maxDownloads!);
      }
      if (current.expiryDays != null) {
        await setExpiry(current.fileId, current.expiryDays!);
      }
      if (current.vanitySlug != null && current.vanitySlug!.isNotEmpty) {
        await setVanitySlug(current.fileId, current.vanitySlug!);
      }
      final storedJob = _box.get(current.fileId);
      if (storedJob != null) {
        current = WebShareJob.fromMap(Map<dynamic, dynamic>.from(storedJob));
      }
      if (TransferQueueService.instance.isCancelled(current.fileId)) {
        throw Exception('Share cancelled by user');
      }
      // ── Step 4: Save Share Record ─────────────────────────────────────────
      current = current.copyWith(
        status: 'completed',
        progress: 1.0,
        completedAt: DateTime.now(),
      );
      await saveWebShareJobIfPresent(_box, current);
      TransferQueueService.instance.updateTask(
        current.fileId,
        status: TransferStatus.completed,
        progress: 1.0,
        currentStage: 'Share Link Ready!',
      );
      await NotificationService.instance.showCompletionNotification(
        title: 'Share Link Ready',
        body: 'Link for ${current.name} is ready to copy.',
        payload: 'transfer_share',
        actions: [
          if (current.shareUrl != null)
            AndroidNotificationAction(
              'copy_url:${current.shareUrl}',
              'Copy Link',
              showsUserInterface: true,
            ),
          const AndroidNotificationAction(
            'view_shared',
            'View Shares',
            showsUserInterface: true,
          ),
        ],
      );
      // ── Step 5: Upload Thumbnail ──────────────────────────────────────────
      final cachedFile =
          Hive.box<FileRecord>(AppConstants.filesBox).get(current.fileId);
      if (cachedFile?.thumbnailFileId != null) {
        try {
          final thumbData = await ServiceLocator.instance.thumbnailRepository
              .getThumbnailData(cachedFile!);
          if (thumbData != null) {
            Uint8List? thumbBytes;
            if (thumbData is Uint8List) {
              thumbBytes = thumbData;
            } else if (thumbData is String) {
              thumbBytes = await readFileBytes(thumbData);
            }
            if (thumbBytes != null) {
              await _apiClient.uploadThumbnailRemote(
                current.storageToId!,
                current.ownerToken!,
                thumbBytes,
              );
            }
          }
        } catch (e) {
          AppLogger.w(
            'Failed to upload web thumbnail: $e',
            tag: 'WebShareQueue',
          );
        }
      }

      DomainEventBus.instance.fire(
        WebShareCompletedEvent(current.fileId, current.shareUrl ?? ''),
      );
      AppLogger.i('Share complete: ${current.name}', tag: 'WebShareQueue');
    } catch (e) {
      final stopped = TransferQueueService.instance.isCancelled(current.fileId);
      if (current.status != 'completed' &&
          current.storageToId != null &&
          current.ownerToken != null) {
        try {
          await _apiClient.deleteShareRemote(
              current.storageToId!, current.ownerToken!);
        } catch (e) {
          AppLogger.w('Web share cleanup failed: $e', tag: 'WebShareQueue');
        }
      }
      AppLogger.e(
        'Web share ${stopped ? 'cancelled' : 'failed'} for ${current.name}: $e',
        tag: 'WebShareQueue',
      );
      current = current.copyWith(
        status: stopped ? 'cancelled' : 'failed',
        error: stopped ? null : e.toString(),
        clearShareUrl: true,
      );
      await saveWebShareJobIfPresent(_box, current);
      TransferQueueService.instance.updateTask(
        current.fileId,
        status: stopped ? TransferStatus.cancelled : TransferStatus.failed,
        error: stopped ? null : e.toString(),
      );
      if (!stopped) {
        await NotificationService.instance.showCompletionNotification(
          title: 'Share Failed',
          body: 'Failed to share ${current.name}',
          bigText: 'Failed to share ${current.name}\n\nError: $e',
          payload: 'transfer_share',
        );
      }
    }
  }

  late final WebShareSettingsService _settings = WebShareSettingsService(
    apiClient: _apiClient,
    box: _box,
  );

  Future<void> deleteShare(String fileId) async {
    final status = (_box.get(fileId) as Map?)?['status'];
    if (const ['queued', 'downloading', 'uploading'].contains(status)) {
      TransferQueueService.instance.cancelTask(fileId);
    }
    await _settings.deleteShare(fileId);
  }

  Future<void> setPassword(String fileId, String password) =>
      _settings.setPassword(fileId, password);
  Future<void> setExpiry(String fileId, int days) =>
      _settings.setExpiry(fileId, days);
  Future<void> setMaxDownloads(String fileId, int? maxDownloads) =>
      _settings.setMaxDownloads(fileId, maxDownloads);
  Future<void> setVanitySlug(String fileId, String vanitySlug) =>
      _settings.setVanitySlug(fileId, vanitySlug);
}
