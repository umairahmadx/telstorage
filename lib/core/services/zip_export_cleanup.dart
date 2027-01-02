/*
 * File: zip_export_cleanup.dart
 * Description: Shared cancellation cleanup for folder ZIP exports.
 */

import '../models/transfer_task.dart';
import '../utils/local_file_stub.dart'
    if (dart.library.io) '../utils/local_file_native.dart';
import 'service_locator.dart';
import 'transfer_queue_service.dart';

/// Marks a cancelled ZIP export in Hive and the transfer queue, optionally
/// deleting an already-saved archive produced while cancellation arrived.
Future<void> cleanupCancelledZipExport({
  required String taskId,
  required String zipName,
  required double sizeMb,
  String? savedPath,
}) async {
  if (savedPath != null) {
    try {
      await deleteLocalFileIfExists(savedPath);
    } catch (_) {}
  }
  try {
    if (ServiceLocator.instance.isInitialized) {
      await ServiceLocator.instance.downloadQueue.addOrUpdateZipJob(
        fileId: taskId,
        name: zipName,
        mimeType: 'application/zip',
        sizeMb: sizeMb,
        status: 'cancelled',
      );
    }
  } catch (_) {}
  TransferQueueService.instance.updateTask(
    taskId,
    status: TransferStatus.cancelled,
    currentStage: 'Cancelled',
  );
}
