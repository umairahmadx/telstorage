/*
 * File: app_cache_manager.dart
 * Description: Central cache manager computing multi-partition disk sizes, managing user-defined limits, and executing LRU evictions.
 */

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/app_logger.dart';
import 'document_viewer_cache_service.dart';
import 'image_viewer_cache_service.dart';
import 'lru_folder_cache_service.dart';
import 'service_locator.dart';
import 'video_chunk_cache_manager.dart';
import 'video_stream_server.dart';

/// Data model representing storage utilization across segregated cache partitions.
class CachePartitionStats {
  /// Thumbnail disk cache size in bytes.
  final int thumbnailBytes;

  /// Count of cached thumbnail files.
  final int thumbnailCount;

  /// Full-resolution image viewer cache size in bytes.
  final int imageCacheBytes;

  /// Count of cached full-resolution image files.
  final int imageCacheCount;

  /// Cached PDF and document viewer files in bytes.
  final int documentCacheBytes;

  /// Count of cached PDF and document files.
  final int documentCacheCount;

  /// Local database & partition metadata size in bytes.
  final int databaseBytes;

  /// Temporary chunk and transfer cache in bytes.
  final int tempBytes;

  /// User-configured total cache limit in megabytes.
  final int limitMb;

  /// Constructs CachePartitionStats.
  const CachePartitionStats({
    required this.thumbnailBytes,
    required this.thumbnailCount,
    this.imageCacheBytes = 0,
    this.imageCacheCount = 0,
    this.documentCacheBytes = 0,
    this.documentCacheCount = 0,
    required this.databaseBytes,
    required this.tempBytes,
    required this.limitMb,
  });

  /// Total combined cache size in bytes.
  int get totalBytes =>
      thumbnailBytes +
      imageCacheBytes +
      documentCacheBytes +
      databaseBytes +
      tempBytes;

  /// Total combined cache size in megabytes.
  double get totalMb => totalBytes / (1024 * 1024);

  /// Formatted total cache string (e.g. "24.5 MB").
  String get formattedTotal => _formatBytes(totalBytes);

  /// Formatted thumbnail cache string.
  String get formattedThumbnails => _formatBytes(thumbnailBytes);

  /// Formatted image cache string.
  String get formattedImageCache => _formatBytes(imageCacheBytes);

  /// Formatted document cache string.
  String get formattedDocumentCache => _formatBytes(documentCacheBytes);

  /// Formatted database cache string.
  String get formattedDatabase => _formatBytes(databaseBytes);

  /// Formatted temp cache string.
  String get formattedTemp => _formatBytes(tempBytes);

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Central service calculating live cache utilization, limits, and cleanup routines.
class AppCacheManager {
  AppCacheManager._();

  /// Singleton instance of AppCacheManager.
  static final AppCacheManager instance = AppCacheManager._();

  static const String _prefCacheLimitKey = 'app_cache_limit_mb';

  /// Listenable notifier bumped whenever any cache partition is mutated.
  final ValueNotifier<int> cacheChangeNotifier = ValueNotifier(0);

  /// Broadcasts cache mutation event across active UI components.
  void notifyCacheChanged() {
    cacheChangeNotifier.value++;
  }

  /// Default cache ceiling in megabytes (250 MB).
  static const int defaultCacheLimitMb = 250;

  /// Available selectable cache limit steps in megabytes.
  static const List<int> supportedLimitsMb = [50, 100, 250, 500, 1024, 2048];

  /// Loads current user cache limit setting in megabytes.
  Future<int> getCacheLimitMb() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_prefCacheLimitKey) ?? defaultCacheLimitMb;
    } catch (_) {
      return defaultCacheLimitMb;
    }
  }

  /// Sets user cache limit and runs LRU eviction if current cache exceeds budget.
  Future<void> setCacheLimitMb(int limitMb) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefCacheLimitKey, limitMb);
      AppLogger.i('Cache limit updated to $limitMb MB', tag: 'AppCacheManager');
      await enforceCacheLimit(limitMb);
    } catch (e) {
      AppLogger.w('Failed to set cache limit: $e', tag: 'AppCacheManager');
    }
  }

  /// Computes live storage sizes across all segregated cache partitions.
  Future<CachePartitionStats> getPartitionStats() async {
    if (kIsWeb) {
      final limitMb = await getCacheLimitMb();
      return CachePartitionStats(
        thumbnailBytes: 0,
        thumbnailCount: 0,
        imageCacheBytes: 0,
        imageCacheCount: 0,
        databaseBytes: 0,
        tempBytes: 0,
        limitMb: limitMb,
      );
    }

    try {
      final limitMb = await getCacheLimitMb();
      final tempDir = await getTemporaryDirectory();
      final appDocDir = await getApplicationDocumentsDirectory();

      // 1. Thumbnail Partition
      int thumbBytes = 0;
      int thumbCount = 0;
      final thumbDir = Directory('${tempDir.path}/thumbnails');
      final videoThumbDir = Directory('${tempDir.path}/video_thumbs');

      if (thumbDir.existsSync()) {
        for (final file in thumbDir.listSync(followLinks: false)) {
          if (file is File) {
            thumbBytes += file.lengthSync();
            thumbCount++;
          }
        }
      }
      if (videoThumbDir.existsSync()) {
        for (final file in videoThumbDir.listSync(followLinks: false)) {
          if (file is File) {
            thumbBytes += file.lengthSync();
            thumbCount++;
          }
        }
      }

      // 2. Full-Resolution Image Cache Partition
      int imgBytes = 0;
      int imgCount = 0;
      final imageCacheDir = Directory('${tempDir.path}/image_cache');
      if (imageCacheDir.existsSync()) {
        for (final file in imageCacheDir.listSync(followLinks: false)) {
          if (file is File) {
            imgBytes += file.lengthSync();
            imgCount++;
          }
        }
      }

      // 3. Document / PDF Cache Partition
      int docBytes = 0;
      int docCount = 0;
      final docDir = Directory('${tempDir.path}/document_cache');
      if (docDir.existsSync()) {
        for (final file in docDir.listSync(followLinks: false)) {
          if (file is File) {
            docBytes += file.lengthSync();
            docCount++;
          }
        }
      }

      // 4. Database & Folder Partition Cache
      int dbBytes = 0;
      if (appDocDir.existsSync()) {
        for (final file in appDocDir.listSync(followLinks: false)) {
          if (file is File &&
              (file.path.endsWith('.hive') ||
                  file.path.endsWith('.lock') ||
                  file.path.contains('partition'))) {
            dbBytes += file.lengthSync();
          }
        }
      }

      // 5. Temporary / Transfer Chunk Cache (app-owned entries only)
      int tempBytes = 0;
      if (tempDir.existsSync()) {
        for (final entity in tempDir.listSync(followLinks: false)) {
          if (!_isOwnedTempEntry(entity)) continue;
          if (entity is File) {
            tempBytes += entity.lengthSync();
          } else if (entity is Directory) {
            for (final child
                in entity.listSync(recursive: true, followLinks: false)) {
              if (child is File) tempBytes += child.lengthSync();
            }
          }
        }
      }
      tempBytes +=
          await VideoChunkCacheManager.instance.getTotalVideoCacheBytes();

      return CachePartitionStats(
        thumbnailBytes: thumbBytes,
        thumbnailCount: thumbCount,
        imageCacheBytes: imgBytes,
        imageCacheCount: imgCount,
        documentCacheBytes: docBytes,
        documentCacheCount: docCount,
        databaseBytes: dbBytes,
        tempBytes: tempBytes,
        limitMb: limitMb,
      );
    } catch (e) {
      AppLogger.w('Failed to compute partition stats: $e',
          tag: 'AppCacheManager');
      final limitMb = await getCacheLimitMb();
      return CachePartitionStats(
        thumbnailBytes: 0,
        thumbnailCount: 0,
        imageCacheBytes: 0,
        imageCacheCount: 0,
        databaseBytes: 0,
        tempBytes: 0,
        limitMb: limitMb,
      );
    }
  }

  /// Clears only the media thumbnail cache partition.
  Future<void> clearThumbnailCache() async {
    try {
      if (ServiceLocator.instance.isInitialized) {
        ServiceLocator.instance.thumbnailRepository.clearForCacheReset();
      }
      if (kIsWeb) {
        notifyCacheChanged();
        return;
      }
      final tempDir = await getTemporaryDirectory();
      final thumbDir = Directory('${tempDir.path}/thumbnails');
      final videoThumbDir = Directory('${tempDir.path}/video_thumbs');

      if (thumbDir.existsSync()) thumbDir.deleteSync(recursive: true);
      if (videoThumbDir.existsSync()) videoThumbDir.deleteSync(recursive: true);

      notifyCacheChanged();
      AppLogger.i('Thumbnail cache partition cleared', tag: 'AppCacheManager');
    } catch (e) {
      AppLogger.e('Error clearing thumbnail cache: $e', tag: 'AppCacheManager');
    }
  }

  /// Clears only the full-resolution image viewer cache partition.
  Future<void> clearImageCache() async {
    try {
      ImageViewerCacheService.instance.clearForCacheReset();
      if (kIsWeb) {
        notifyCacheChanged();
        return;
      }
      final tempDir = await getTemporaryDirectory();
      final imageCacheDir = Directory('${tempDir.path}/image_cache');
      if (imageCacheDir.existsSync()) imageCacheDir.deleteSync(recursive: true);
      notifyCacheChanged();
      AppLogger.i('Image cache partition cleared', tag: 'AppCacheManager');
    } catch (e) {
      AppLogger.e('Error clearing image cache: $e', tag: 'AppCacheManager');
    }
  }

  static const _ownedTempPrefixes = ['telstorage_'];

  bool _isOwnedTempEntry(FileSystemEntity entity) {
    final name = p.basename(entity.path);
    return _ownedTempPrefixes.any(name.startsWith);
  }

  /// Clears in-flight chunk downloads and app-owned temporary files.
  ///
  /// Restricted to TelStorage prefixes because desktop targets share the
  /// system temp directory with other applications.
  Future<void> clearTempCache() async {
    if (kIsWeb) return;
    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        for (final entity in tempDir.listSync(followLinks: false)) {
          if (!_isOwnedTempEntry(entity)) continue;
          try {
            entity.deleteSync(recursive: entity is Directory);
          } catch (_) {}
        }
      }
      VideoStreamServer.instance.pipeliner.cancelAll();
      await VideoStreamServer.instance.prefetchCoordinator.cancelAll();
      await VideoChunkCacheManager.instance.clearVideoCache();
      notifyCacheChanged();
      AppLogger.i('Temporary chunk cache cleared', tag: 'AppCacheManager');
    } catch (e) {
      AppLogger.e('Error clearing temp cache: $e', tag: 'AppCacheManager');
    }
  }

  /// Clears in-memory LRU folder partitions.
  Future<void> clearFolderPartitionCache() async {
    LruFolderCacheService.instance.clear();
    AppLogger.i('Folder partition memory cache cleared',
        tag: 'AppCacheManager');
  }

  /// Clears only the cached PDF and document files.
  Future<void> clearDocumentCache() async {
    try {
      DocumentViewerCacheService.instance.clearForCacheReset();
      if (kIsWeb) {
        notifyCacheChanged();
        return;
      }
      final tempDir = await getTemporaryDirectory();
      final docDir = Directory('${tempDir.path}/document_cache');
      if (docDir.existsSync()) docDir.deleteSync(recursive: true);
      notifyCacheChanged();
      AppLogger.i('Document cache partition cleared', tag: 'AppCacheManager');
    } catch (e) {
      AppLogger.e('Error clearing document cache: $e', tag: 'AppCacheManager');
    }
  }

  /// Clears all segregated local caches.
  Future<void> clearAllCache() async {
    await clearThumbnailCache();
    await clearImageCache();
    await clearDocumentCache();
    await clearTempCache();
    await clearFolderPartitionCache();
    notifyCacheChanged();
    AppLogger.i('All local cache partitions successfully flushed',
        tag: 'AppCacheManager');
  }

  /// Enforces user-configured cache ceiling using LRU eviction on oldest thumbnail and image files.
  Future<void> enforceCacheLimit([int? overrideLimitMb]) =>
      enforceCacheLimitForActiveFile(null, overrideLimitMb);

  /// Enforces the cache ceiling while preserving [cachePath] for the active viewer.
  Future<void> enforceCacheLimitKeeping(String cachePath,
          [int? overrideLimitMb]) =>
      _enforceCacheLimit(null, overrideLimitMb, cachePath);

  /// Enforces the cache ceiling while preferring to keep [activeFileId]'s
  /// video chunks when video eviction is required.
  Future<void> enforceCacheLimitForActiveFile(
    String? activeFileId, [
    int? overrideLimitMb,
  ]) =>
      _enforceCacheLimit(activeFileId, overrideLimitMb, null);

  Future<void> _enforceCacheLimit(
    String? activeFileId,
    int? overrideLimitMb,
    String? preserveCachePath,
  ) async {
    if (kIsWeb) return;
    try {
      final limitMb = overrideLimitMb ?? await getCacheLimitMb();
      final maxBytes = limitMb * 1024 * 1024;
      final stats = await getPartitionStats();

      if (stats.totalBytes <= maxBytes) return;

      AppLogger.i(
        'Cache size (${stats.formattedTotal}) exceeds limit ($limitMb MB). Running LRU eviction...',
        tag: 'AppCacheManager',
      );

      final tempDir = await getTemporaryDirectory();
      final thumbDir = Directory('${tempDir.path}/thumbnails');
      final videoThumbDir = Directory('${tempDir.path}/video_thumbs');
      final imageCacheDir = Directory('${tempDir.path}/image_cache');
      final docDir = Directory('${tempDir.path}/document_cache');

      final List<File> imageFiles = [];
      if (imageCacheDir.existsSync()) {
        imageFiles.addAll(imageCacheDir.listSync().whereType<File>());
        imageFiles.sort(
            (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
      }

      final List<File> docFiles = [];
      if (docDir.existsSync()) {
        docFiles.addAll(docDir.listSync().whereType<File>());
        docFiles.sort(
            (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
      }

      final List<File> thumbFiles = [];
      if (thumbDir.existsSync()) {
        thumbFiles.addAll(thumbDir.listSync().whereType<File>());
      }
      if (videoThumbDir.existsSync()) {
        thumbFiles.addAll(videoThumbDir.listSync().whereType<File>());
      }
      thumbFiles
          .sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));

      // Evict large full-resolution image files and document files first, then thumbnails
      final videoBytesBefore =
          await VideoChunkCacheManager.instance.getTotalVideoCacheBytes();
      final List<File> files = [...imageFiles, ...docFiles, ...thumbFiles];

      var evictedAny = false;
      var freedBytes = 0;
      if (files.isNotEmpty) {
        final targetBytesToFree = stats.totalBytes - (maxBytes * 0.85).toInt();

        for (final file in files) {
          if (freedBytes >= targetBytesToFree) break;
          if (preserveCachePath != null && file.path == preserveCachePath) {
            continue;
          }
          try {
            final len = file.lengthSync();
            file.deleteSync();
            freedBytes += len;
            evictedAny = true;
          } catch (_) {}
        }
        AppLogger.i(
            'LRU eviction freed ${(freedBytes / 1024).toStringAsFixed(1)} KB',
            tag: 'AppCacheManager');
      }

      // Video chunks share the budget with database, temp, and other
      // partitions; only evict them down to the remaining allowance.
      final remainingTotal = stats.totalBytes - freedBytes;
      if (remainingTotal > maxBytes && videoBytesBefore > 0) {
        final nonVideoBytes =
            (remainingTotal - videoBytesBefore).clamp(0, remainingTotal);
        final videoBudget = (maxBytes - nonVideoBytes).clamp(0, maxBytes);
        await VideoChunkCacheManager.instance.evictOldestIfNeeded(
          maxSizeBytes: videoBudget,
          activeFileId: activeFileId,
        );
        final videoBytesAfter =
            await VideoChunkCacheManager.instance.getTotalVideoCacheBytes();
        if (videoBytesAfter < videoBytesBefore) evictedAny = true;
      }
      if (evictedAny) notifyCacheChanged();
    } catch (e) {
      AppLogger.w('enforceCacheLimit warning: $e', tag: 'AppCacheManager');
    }
  }
}
