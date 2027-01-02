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
  try {
    final resumeKeys = <String>{
      if (activeResumeKey != null && activeResumeKey.isNotEmpty)
        activeResumeKey,
      if (fileHash != null && fileHash.isNotEmpty) fileHash,
    };
    for (final key in resumeKeys) {
      final cachedThumb =
          ChunkResumeService.instance.getCachedThumbnailMessageId(key);
      if (cachedThumb != null && cachedThumb > 0) {
        uniqueIds.add(cachedThumb);
      }
      for (final chunk
          in ChunkResumeService.instance.getUploadedChunks(key).values) {
        if (chunk.messageId > 0) uniqueIds.add(chunk.messageId);
      }
    }
  } catch (_) {}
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
