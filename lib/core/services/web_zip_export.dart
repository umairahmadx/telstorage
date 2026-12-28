/*
 * File: web_zip_export.dart
 * Description: In-memory ZIP packaging and browser download export for folder operations on web.
 */

import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/zip_archive_service.dart';
import 'package:telstorage/core/utils/app_logger.dart';

/// Builds and downloads ZIP archives entirely in memory for browser targets.
abstract final class WebZipExport {
  /// Whether the current build target is a browser.
  static bool get isWeb => kIsWeb;

  /// Downloads every item and packages it into an in-memory ZIP payload.
  static Future<Uint8List> buildZipBytes({
    required List<FolderFileItem> items,
    required DownloadServiceContract downloadService,
    required String transferId,
    void Function(double progress, String status)? onProgress,
  }) async {
    final archive = Archive();
    final usedPaths = <String>{};
    final total = items.length;
    for (var i = 0; i < total; i++) {
      if (ZipArchiveService.isTaskCancelled(transferId)) {
        throw Exception('Share or export cancelled by user');
      }
      final item = items[i];
      final base = total > 0 ? (i / total) * 0.9 : 0.0;
      final span = total > 0 ? (1.0 / total) * 0.9 : 0.9;
      onProgress?.call(base, 'Downloading ${i + 1}/$total: ${item.file.name}');
      final bytes = await downloadService.downloadFile(
        item.file,
        (chunkProgress, _) => onProgress?.call(
          base + chunkProgress * span,
          'Downloading ${i + 1}/$total: ${item.file.name}',
        ),
      );
      final safePath = ZipArchiveService.disambiguateArchivePath(
        item.relativePath,
        usedPaths,
      );
      archive.addFile(ArchiveFile(safePath, bytes.length, bytes));
    }
    onProgress?.call(0.92, 'Compressing folder into ZIP…');
    final encoded = ZipEncoder().encode(archive);
    onProgress?.call(1.0, 'ZIP archive ready');
    return Uint8List.fromList(encoded);
  }

  /// Downloads a folder archive through the browser (web equivalent of exportFolderAsZip).
  static Future<String?> exportFolderAsZip({
    required FolderRecord folder,
    required List<FolderFileItem> items,
    required DownloadServiceContract downloadService,
  }) async {
    final taskId = 'zip_${folder.id}_${DateTime.now().millisecondsSinceEpoch}';
    final cleanFolderName = FolderTraversalService.sanitizeSegment(folder.name);
    final zipName = '$cleanFolderName.zip';
    final stats = FolderTraversalService.calculateStats(items);

    if (items.isEmpty) {
      TransferQueueService.instance.addTask(
        TransferTask(
          id: taskId,
          name: zipName,
          type: TransferType.download,
          sizeMb: 0,
          addedAt: DateTime.now(),
          status: TransferStatus.failed,
          error: 'Folder contains no files to archive',
          currentStage: 'Folder is empty',
        ),
      );
      return null;
    }

    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: zipName,
        type: TransferType.download,
        sizeMb: stats.totalSizeMb,
        addedAt: DateTime.now(),
        status: TransferStatus.preparing,
        currentStage: 'Preparing archive…',
      ),
    );

    try {
      if (ServiceLocator.instance.isInitialized) {
        await ServiceLocator.instance.downloadQueue.addOrUpdateZipJob(
          fileId: taskId,
          name: zipName,
          mimeType: 'application/zip',
          sizeMb: stats.totalSizeMb,
          status: 'downloading',
          progress: 0.0,
          addedAt: DateTime.now(),
          subpath: 'zip',
        );
      }
    } catch (e) {
      AppLogger.e('Failed to initialize ZIP tracking: $e', tag: 'ZipArchive');
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.failed,
        error: 'Failed to initialize download tracking: $e',
        currentStage: 'Initialization failed',
      );
      return null;
    }

    try {
      final zipBytes = await buildZipBytes(
        items: items,
        downloadService: downloadService,
        transferId: taskId,
        onProgress: (p, stage) {
          TransferQueueService.instance.updateTask(
            taskId,
            progress: p * 0.85,
            currentStage: stage,
          );
        },
      );
      if (ZipArchiveService.isTaskCancelled(taskId)) {
        throw Exception('Share or export cancelled by user');
      }
      TransferQueueService.instance.updateTask(
        taskId,
        progress: 0.95,
        currentStage: 'Starting browser download…',
      );
      final saveResult = await downloadService.saveAndOpen(
        zipBytes,
        zipName,
        subpath: 'zip',
      );
      if (!saveResult.success) throw Exception(saveResult.message);
      if (ZipArchiveService.isTaskCancelled(taskId)) {
        throw Exception('Share or export cancelled by user');
      }

      if (ServiceLocator.instance.isInitialized) {
        await ServiceLocator.instance.downloadQueue.addOrUpdateZipJob(
          fileId: taskId,
          name: zipName,
          mimeType: 'application/zip',
          sizeMb: stats.totalSizeMb,
          status: 'completed',
          localPath: saveResult.savedPath,
          completedAt: DateTime.now(),
          progress: 1.0,
        );
      }
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.completed,
        progress: 1.0,
        currentStage: 'Export completed',
      );
      await NotificationService.instance.showCompletionNotification(
        title: 'Folder ZIP Exported',
        body: '$zipName has been downloaded by the browser.',
        payload: 'transfer_download',
      );
      return saveResult.savedPath;
    } catch (e, st) {
      final cancelled = ZipArchiveService.isTaskCancelled(taskId);
      AppLogger.e(
        'Web ZIP export failed for "${folder.name}": $e',
        error: e,
        stackTrace: st,
        tag: 'ZipArchive',
      );
      try {
        if (ServiceLocator.instance.isInitialized) {
          await ServiceLocator.instance.downloadQueue.addOrUpdateZipJob(
            fileId: taskId,
            name: zipName,
            mimeType: 'application/zip',
            sizeMb: stats.totalSizeMb,
            status: cancelled ? 'cancelled' : 'failed',
            error: cancelled ? null : e.toString(),
          );
        }
      } catch (_) {}
      TransferQueueService.instance.updateTask(
        taskId,
        status: cancelled ? TransferStatus.cancelled : TransferStatus.failed,
        error: cancelled ? null : e.toString(),
        currentStage: cancelled ? 'Cancelled' : 'Export failed: $e',
      );
      if (!cancelled) {
        await NotificationService.instance.showCompletionNotification(
          title: 'ZIP Export Failed',
          body: 'Failed to export ${folder.name}.zip',
          bigText: 'Failed to export ${folder.name}.zip\n\nError: $e',
          payload: 'transfer_download',
        );
      }
      return null;
    }
  }
}
