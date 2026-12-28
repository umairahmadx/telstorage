/*
 * File: upload_cancel_cleanup.dart
 * Description: Best-effort remote and resume-cache cleanup for cancelled uploads.
 */

import 'chunk_resume_service.dart';
import 'telegram_service.dart';

/// Deletes messages uploaded for a cancelled transfer and clears resume cache.
Future<void> cleanupCancelledUpload({
  required TelegramService telegram,
  required List<int> messageIds,
  String? activeResumeKey,
  String? fileHash,
}) async {
  final uniqueIds = messageIds.where((id) => id > 0).toSet();
  if (uniqueIds.isNotEmpty) {
    try {
      await telegram.deleteMessages(uniqueIds.toList());
    } catch (_) {}
  }
  try {
    if (activeResumeKey != null) {
      await ChunkResumeService.instance.clearFileCache(activeResumeKey);
    }
    if (fileHash != null &&
        fileHash.isNotEmpty &&
        fileHash != activeResumeKey) {
      await ChunkResumeService.instance.clearFileCache(fileHash);
    }
  } catch (_) {}
}
