/*
 * File: upload_batch_sync.dart
 * Description: Commits upload batch metadata with a pending-action fallback so transient update failures are retried by the sync queue.
 */

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../constants/app_constants.dart';
import '../models/pending_action.dart';
import '../utils/app_logger.dart';
import 'metadata_service.dart';
import 'service_locator.dart';

/// Applies [filesDataList] to global metadata, queueing pending add-file
/// actions when the batch call fails so completion is not silently lost.
Future<void> commitUploadBatchWithFallback(
  MetadataService metadata,
  List<Map<String, dynamic>> filesDataList,
) async {
  if (filesDataList.isEmpty) return;
  try {
    await metadata.addBatchFiles(filesDataList);
  } catch (e) {
    AppLogger.w(
      'Batch metadata update failed ($e), enqueuing background sync',
      tag: 'UploadService',
    );
    if (!Hive.isBoxOpen(AppConstants.pendingActionsBox)) rethrow;
    final box = Hive.box<PendingAction>(AppConstants.pendingActionsBox);
    for (final fileMeta in filesDataList) {
      final pending = PendingAction(
        id: const Uuid().v4(),
        actionType: AppConstants.actionAddFileMeta,
        payload: {'fileMeta': fileMeta},
        timestamp: DateTime.now(),
      );
      await box.put(pending.id, pending);
    }
    if (ServiceLocator.instance.isInitialized) {
      ServiceLocator.instance.syncQueue.processQueue();
    }
  }
}
