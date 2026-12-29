/*
 * File: deleted_file_cache_cleanup.dart
 * Description: Best-effort eviction of local caches and download state for a
 * deleted file, isolated per cache so one failure does not skip the rest.
 */

import '../utils/thumbnail_helper_native.dart'
    if (dart.library.js_interop) '../utils/thumbnail_helper_web.dart';
import 'chunk_resume_service.dart';
import 'document_viewer_cache_service.dart';
import 'image_viewer_cache_service.dart';
import 'service_locator.dart';

/// Evicts thumbnail, viewer, resume, and download caches for [fileId].
Future<void> cleanupDeletedFileLocalState(
  String fileId, {
  String? sha256Hash,
}) async {
  try {
    if (ServiceLocator.instance.isInitialized) {
      await ServiceLocator.instance.thumbnailRepository.evict(fileId);
    } else {
      await ThumbnailHelper.deleteCachedThumbnail(fileId);
    }
  } catch (_) {}

  if (sha256Hash != null && sha256Hash.isNotEmpty) {
    try {
      await ChunkResumeService.instance.clearFileCache(sha256Hash);
    } catch (_) {}
  }

  try {
    await ImageViewerCacheService.instance.evict(fileId);
  } catch (_) {}

  try {
    await DocumentViewerCacheService.instance.evict(fileId);
  } catch (_) {}

  try {
    if (ServiceLocator.instance.isInitialized) {
      await ServiceLocator.instance.downloadQueue.deleteJobAndLocalFile(fileId);
    }
  } catch (_) {}
}
