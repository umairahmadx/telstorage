/*
 * File: upload_retry.dart
 * Description: Retry helper for transient upload failures.
 */

import '../utils/app_logger.dart';
import 'transfer_queue_service.dart';

/// Waits while [taskId] is paused and throws if it was cancelled.
Future<void> waitForUploadResume(String taskId) async {
  while (TransferQueueService.instance.isPaused(taskId) &&
      !TransferQueueService.instance.isCancelled(taskId)) {
    await Future.delayed(const Duration(seconds: 1));
  }
  TransferQueueService.instance.throwIfCancelled(taskId);
}

/// Retries [fn] up to [maxAttempts] times for transient failures.
Future<T> retryUpload<T>(
  Future<T> Function() fn, {
  int maxAttempts = 3,
}) async {
  for (int attempt = 1;; attempt++) {
    try {
      return await fn();
    } catch (e) {
      if (e.toString().contains('cancelled by user')) rethrow;
      if (attempt >= maxAttempts) rethrow;
      AppLogger.w('Upload attempt $attempt failed ($e), retrying…',
          tag: 'UploadService');
      await Future.delayed(Duration(seconds: 1 << (attempt - 1)));
    }
  }
}
