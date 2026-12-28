/*
 * File: image_viewer_cache_service.dart
 * Description: High-performance LRU image cache service managing full-resolution previews, deduplication, and prefetching.
 */

import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/file_record.dart';
import '../utils/app_logger.dart';
import '../utils/app_mime_helper.dart';
import '../utils/file_id_sanitizer.dart';
import '../utils/media_preview_helper.dart';
import 'app_cache_manager.dart';
import 'service_locator.dart';
import 'telegram_rate_limiter.dart';

/// Singleton service responsible for caching full-resolution images for the in-app viewer.
class ImageViewerCacheService {
  ImageViewerCacheService._();

  /// Singleton instance of ImageViewerCacheService.
  static final ImageViewerCacheService instance = ImageViewerCacheService._();

  /// In-flight download futures deduplication map.
  final Map<String, Future<File?>> _inFlightDownloads = {};

  /// In-flight web byte download futures deduplication map.
  final Map<String, Future<Uint8List?>> _inFlightWebDownloads = {};

  /// Per-file eviction versions invalidating in-flight cache writes.
  final Map<String, int> _evictionVersions = {};

  /// Bounded LRU cache of full-resolution web image bytes.
  final LinkedHashMap<String, Uint8List> _webMemoryCache = LinkedHashMap();

  /// Maximum number of full-resolution images held in memory on web.
  static const int _maxWebMemoryEntries = 16;

  /// Returns a cached web image payload and promotes it to most-recently-used.
  Uint8List? _readWebMemory(String fileId) {
    final bytes = _webMemoryCache.remove(fileId);
    if (bytes == null) return null;
    _webMemoryCache[fileId] = bytes;
    return bytes;
  }

  /// Stores a web image payload while evicting the oldest entry past the cap.
  void _writeWebMemory(String fileId, Uint8List bytes) {
    _webMemoryCache.remove(fileId);
    _webMemoryCache[fileId] = bytes;
    while (_webMemoryCache.length > _maxWebMemoryEntries) {
      _webMemoryCache.remove(_webMemoryCache.keys.first);
    }
  }

  /// Clears memory and invalidates in-flight downloads during cache reset.
  void clearForCacheReset() {
    final ids = {..._inFlightDownloads.keys, ..._inFlightWebDownloads.keys};
    for (final id in ids) {
      _evictionVersions[id] = (_evictionVersions[id] ?? 0) + 1;
    }
    _inFlightDownloads.clear();
    _inFlightWebDownloads.clear();
    _webMemoryCache.clear();
  }

  /// Validates whether a given FileRecord represents a viewable image.
  static bool isImageRecord(FileRecord file) {
    final mime = file.mimeType.toLowerCase();
    if (mime.startsWith('image/')) return true;
    return AppMimeHelper.isImageExtension(file.name);
  }

  /// Resolves the dedicated local cache file path for an image.
  Future<File> getCacheTargetFile(FileRecord file) async {
    final tempDir = await getTemporaryDirectory();
    final cacheDir = Directory('${tempDir.path}/image_cache');
    if (!cacheDir.existsSync()) {
      cacheDir.createSync(recursive: true);
    }

    final ext = p.extension(file.name).toLowerCase();
    final cleanExt = ext.replaceFirst('.', '');
    final isConvertedToJpeg = {
      'cr2',
      'cr3',
      'nef',
      'arw',
      'dng',
      'bay',
      'raw',
      'eps',
      'jp2',
      'j2k',
      'j2c',
      'jpx',
      'jxl',
    }.contains(cleanExt);
    final safeExt =
        isConvertedToJpeg ? '.jpg' : (ext.isNotEmpty ? ext : '.jpg');
    final safeId = sanitizeFileIdForStorage(file.fileId);
    return File('${cacheDir.path}/$safeId$safeExt');
  }

  /// Checks if a full-resolution image is already cached on disk or downloaded.
  /// If cached, touches its access time to maintain true LRU recency.
  Future<File?> getCachedImageFile(FileRecord file) async {
    if (kIsWeb) return null;

    try {
      final cacheFile = await getCacheTargetFile(file);
      if (cacheFile.existsSync()) {
        try {
          if (cacheFile.lengthSync() == 0) {
            try {
              cacheFile.deleteSync();
            } catch (_) {}
            return null;
          }
          cacheFile.setLastModifiedSync(DateTime.now());
          return cacheFile;
        } catch (_) {}
      }

      // Check permanent completed downloads partition
      if (ServiceLocator.instance.isInitialized) {
        final completedPath =
            ServiceLocator.instance.downloadQueue.getCompletedPath(file.fileId);
        if (completedPath != null) {
          final completedFile = File(completedPath);
          if (completedFile.existsSync()) {
            try {
              if (completedFile.lengthSync() > 0) {
                return completedFile;
              }
            } catch (_) {}
          }
        }
      }
    } catch (e) {
      AppLogger.w(
        'Error checking cached image file: $e',
        tag: 'ImageViewerCacheService',
      );
    }
    return null;
  }

  /// Loads full-resolution bytes for [file] from cache or the network.
  ///
  /// Native targets read the disk cache written by [downloadImageToCache].
  /// Web targets keep a bounded in-memory LRU cache because browsers have no
  /// writable filesystem path and render images from memory.
  Future<Uint8List?> loadViewableBytes(
    FileRecord file, {
    bool isPriority = false,
    void Function(double progress, String status)? onProgress,
  }) async {
    if (kIsWeb) {
      final cached = _readWebMemory(file.fileId);
      if (cached != null) {
        onProgress?.call(1.0, 'Ready');
        return cached;
      }
      final inFlight = _inFlightWebDownloads[file.fileId];
      if (inFlight != null) return inFlight;
      final version = _evictionVersions[file.fileId] ?? 0;
      final future = () async {
        try {
          onProgress?.call(0.05, 'Starting…');
          final rawBytes =
              await ServiceLocator.instance.downloadService.downloadFile(
            file,
            (pct, status) => onProgress?.call(pct, status),
            priority: isPriority
                ? RequestPriority.immediate
                : RequestPriority.background,
          );
          final viewable = await MediaPreviewHelper.prepareViewableBytes(
            rawBytes: rawBytes,
            filename: file.name,
          );
          if ((_evictionVersions[file.fileId] ?? 0) != version) return null;
          _writeWebMemory(file.fileId, viewable);
          onProgress?.call(1.0, 'Ready');
          return viewable;
        } catch (e) {
          AppLogger.w(
            'Failed to download image on web: $e',
            tag: 'ImageViewerCacheService',
          );
          return null;
        } finally {
          if (version == (_evictionVersions[file.fileId] ?? 0)) {
            _inFlightWebDownloads.remove(file.fileId);
          }
        }
      }();

      _inFlightWebDownloads[file.fileId] = future;
      return future;
    }

    try {
      File? cached = await getCachedImageFile(file);
      cached ??= await downloadImageToCache(
        file,
        isPriority: isPriority,
        onProgress: onProgress,
      );
      if (cached == null || !cached.existsSync()) return null;
      return await cached.readAsBytes();
    } catch (e) {
      AppLogger.w(
        'Failed to load viewable image bytes: $e',
        tag: 'ImageViewerCacheService',
      );
      return null;
    }
  }

  /// Evicts cached full-resolution preview file for [fileId].
  Future<void> evict(String fileId) async {
    _evictionVersions[fileId] = (_evictionVersions[fileId] ?? 0) + 1;
    _inFlightDownloads.remove(fileId);
    _inFlightWebDownloads.remove(fileId);
    _webMemoryCache.remove(fileId);
    if (kIsWeb) return;
    try {
      final tempDir = await getTemporaryDirectory();
      final cacheDir = Directory('${tempDir.path}/image_cache');
      if (cacheDir.existsSync()) {
        final safeId = sanitizeFileIdForStorage(fileId);
        final matches = cacheDir.listSync().whereType<File>().where(
              (f) => p.basenameWithoutExtension(f.path) == safeId,
            );
        for (final f in matches) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
    } catch (e) {
      AppLogger.w(
        'Failed to evict image cache for $fileId: $e',
        tag: 'ImageViewerCacheService',
      );
    }
  }

  /// Asynchronously downloads the full-resolution image and caches it on disk.
  Future<File?> downloadImageToCache(
    FileRecord file, {
    bool isPriority = false,
    void Function(double progress, String status)? onProgress,
  }) async {
    if (kIsWeb) return null;

    // Check existing cache hit
    final existing = await getCachedImageFile(file);
    if (existing != null) {
      onProgress?.call(1.0, 'Ready');
      return existing;
    }

    // Deduplicate concurrent in-flight download requests
    if (_inFlightDownloads.containsKey(file.fileId)) {
      return _inFlightDownloads[file.fileId]!;
    }

    final version = _evictionVersions[file.fileId] ?? 0;
    final downloadFuture = () async {
      try {
        onProgress?.call(0.05, 'Starting…');
        final bytes =
            await ServiceLocator.instance.downloadService.downloadFile(
          file,
          (pct, status) {
            onProgress?.call(pct, status);
          },
          priority: isPriority
              ? RequestPriority.immediate
              : RequestPriority.background,
        );
        if ((_evictionVersions[file.fileId] ?? 0) != version) return null;

        final targetFile = await getCacheTargetFile(file);
        final tempStaging = File('${targetFile.path}.tmp');
        final viewableBytes = await MediaPreviewHelper.prepareViewableBytes(
          rawBytes: bytes,
          filename: file.name,
        );
        await tempStaging.writeAsBytes(viewableBytes, flush: true);

        if (targetFile.existsSync()) {
          try {
            targetFile.deleteSync();
          } catch (_) {}
        }
        await tempStaging.rename(targetFile.path);
        if ((_evictionVersions[file.fileId] ?? 0) != version) {
          try {
            targetFile.deleteSync();
          } catch (_) {}
          return null;
        }

        try {
          targetFile.setLastModifiedSync(DateTime.now());
        } catch (_) {}

        // Enforce user-defined cache budget before reporting completion
        await AppCacheManager.instance.enforceCacheLimit();
        AppCacheManager.instance.notifyCacheChanged();

        AppLogger.i(
          'Cached full image ${file.name} (${targetFile.lengthSync()} bytes)',
          tag: 'ImageViewerCacheService',
        );
        return targetFile;
      } catch (e) {
        AppLogger.w(
          'Failed to download image to cache: $e',
          tag: 'ImageViewerCacheService',
        );
        return null;
      } finally {
        if (version == (_evictionVersions[file.fileId] ?? 0)) {
          _inFlightDownloads.remove(file.fileId);
        }
      }
    }();

    _inFlightDownloads[file.fileId] = downloadFuture;
    return downloadFuture;
  }

  /// Prefetches an adjacent image in the folder with low-priority background execution.
  void prefetchImage(FileRecord file) {
    if (!isImageRecord(file)) return;
    if (kIsWeb) {
      if (_webMemoryCache.containsKey(file.fileId) ||
          _inFlightWebDownloads.containsKey(file.fileId)) {
        return;
      }
      loadViewableBytes(file, isPriority: false).catchError((_) => null);
      return;
    }
    getCachedImageFile(file).then((existing) {
      if (existing == null && !_inFlightDownloads.containsKey(file.fileId)) {
        downloadImageToCache(file, isPriority: false).catchError((_) => null);
      }
    });
  }

  /// Shares the image directly to another application as an image binary (not a link).
  Future<void> shareImage(FileRecord file, BuildContext context) async {
    try {
      if (kIsWeb) {
        final bytes = await loadViewableBytes(file, isPriority: true);
        if (!context.mounted) return;
        if (bytes == null) {
          _showMessage(context, 'Failed to download image for sharing.');
          return;
        }
        final shareName = MediaPreviewHelper.viewableFilename(file.name);
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                bytes,
                name: shareName,
                mimeType: shareName != file.name
                    ? 'image/jpeg'
                    : (file.mimeType.isEmpty ? null : file.mimeType),
              ),
            ],
            text: file.name,
            downloadFallbackEnabled: true,
          ),
        );
        return;
      }

      final cachedFile = await resolveNativeShareFile(file, onCacheMiss: () {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Downloading image to share…'),
              duration: Duration(seconds: 1),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      });
      if (cachedFile != null) {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(cachedFile.path)], text: file.name),
        );
      } else if (context.mounted) {
        _showMessage(context, 'Failed to download image for sharing.');
      }
    } catch (e) {
      AppLogger.e(
        'Error sharing image binary: $e',
        tag: 'ImageViewerCacheService',
      );
    }
  }

  /// Resolves the full-resolution file to share on native platforms.
  ///
  /// A cache miss downloads the original image; sharing never substitutes the
  /// thumbnail cache for the requested file.
  @visibleForTesting
  Future<File?> resolveNativeShareFile(
    FileRecord file, {
    VoidCallback? onCacheMiss,
  }) async {
    final cached = await getCachedImageFile(file);
    if (cached != null) return cached;
    onCacheMiss?.call();
    return downloadImageToCache(file, isPriority: true);
  }

  /// Shows a floating snackbar message when [context] is still mounted.
  void _showMessage(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Saves the cached image permanently to user device Downloads or Pictures folder.
  Future<bool> saveToDevice(FileRecord file, BuildContext context) async {
    try {
      if (kIsWeb) {
        final bytes = await loadViewableBytes(file, isPriority: true);
        if (!context.mounted) return false;
        if (bytes == null) {
          _showMessage(context, 'Failed to retrieve image for saving.');
          return false;
        }
        final result = await ServiceLocator.instance.downloadService
            .saveAndOpen(bytes, MediaPreviewHelper.viewableFilename(file.name));
        if (context.mounted) _showMessage(context, result.message);
        return result.success;
      }
      File? sourceFile = await getCachedImageFile(file);
      sourceFile ??= await downloadImageToCache(file, isPriority: true);
      if (sourceFile == null || !sourceFile.existsSync()) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to retrieve image for saving.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return false;
      }
      final saveName = MediaPreviewHelper.saveFilenameForSource(
          file.name, sourceFile.path, (await getCacheTargetFile(file)).path);
      final bytes = await sourceFile.readAsBytes();
      final result = await ServiceLocator.instance.downloadService.saveAndOpen(
        bytes,
        saveName,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return result.success;
    } catch (e) {
      AppLogger.e(
        'Error saving image to device: $e',
        tag: 'ImageViewerCacheService',
      );
      return false;
    }
  }
}
