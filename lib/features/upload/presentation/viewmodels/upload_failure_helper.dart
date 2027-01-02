/*
 * File: upload_failure_helper.dart
 * Description: Marks matching active transfer-queue entries failed when an UploadBloc task fails.
 */

import '../../../../core/models/transfer_task.dart';
import '../../../../core/services/transfer_queue_service.dart';

/// Marks the matching active transfer task for a failed upload as failed.
///
/// When [taskId] is provided only that exact task is updated. Older callers
/// without an id fall back to updating every active task with [fileName].
void markFailedUploadTask(
  TransferQueueService queue, {
  required String fileName,
  required String message,
  String? taskId,
}) {
  for (final task in queue.tasks) {
    final matches = taskId != null ? task.id == taskId : task.name == fileName;
    if (matches &&
        task.status != TransferStatus.completed &&
        task.status != TransferStatus.cancelled &&
        task.status != TransferStatus.failed) {
      queue.updateTask(task.id, status: TransferStatus.failed, error: message);
      if (taskId != null) break;
    }
  }
}
