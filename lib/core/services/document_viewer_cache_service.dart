/*
 * File: document_viewer_cache_service.dart
 * Description: High-performance document cache service managing disk caching, format detection, text decoding, and re-uploading edited files to Telegram.
 */

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/app_cache_manager.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/file_id_sanitizer.dart';
import 'viewer_cache_staging.dart';

/// Singleton service responsible for caching and editing documents.
class DocumentViewerCacheService {
  DocumentViewerCacheService._();

  /// Singleton instance of DocumentViewerCacheService.
  static final DocumentViewerCacheService instance =
      DocumentViewerCacheService._();

  /// In-flight download deduplication map.
  final Map<String, Future<File?>> _inFlightDownloads = {};

  /// In-flight web byte download futures deduplication map.
  final Map<String, Future<Uint8List?>> _inFlightWebDownloads = {};

  /// Per-file eviction versions invalidating in-flight cache writes.
  final Map<String, int> _evictionVersions = {};

  /// Bounded LRU cache of downloaded document bytes for browser sessions.
  final LinkedHashMap<String, Uint8List> _webMemoryCache = LinkedHashMap();

  /// Maximum number of document payloads retained in web memory.
  static const int _maxWebMemoryEntries = 12;

  /// Returns a cached web document payload and promotes it to most-recently-used.
  Uint8List? _readWebMemory(String fileId) {
    final bytes = _webMemoryCache.remove(fileId);
    if (bytes == null) return null;
    _webMemoryCache[fileId] = bytes;
    return bytes;
  }

  /// Stores a web document payload while evicting the oldest entry past the cap.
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

  /// Decodes UTF-8 text with a Latin-1 fallback for legacy encodings.
  static String decodeTextBytes(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return latin1.decode(bytes);
    }
  }

  /// Supported text and code extensions (without leading dot).
  static const Set<String> textExtensions = {
    'txt',
    'md',
    'json',
    'csv',
    'log',
    'dart',
    'py',
    'js',
    'ts',
    'html',
    'css',
    'xml',
    'yaml',
    'yml',
    'toml',
    'ini',
    'cfg',
    'sh',
    'bat',
    'sql',
    'env',
    'gitignore',
    'properties',
    'gradle',
    'swift',
    'kt',
    'java',
    'c',
    'cpp',
    'h',
    'rs',
    'go',
    'rb',
    'php',
    'lua',
  };

  /// Supported Office extensions (without leading dot).
  static const Set<String> officeExtensions = {
    'docx',
    'xlsx',
    'pptx',
    'doc',
    'xls',
    'ppt',
    'odt',
    'ods',
    'odp',
  };

  static String _extensionOf(String filename) {
    final lower = filename.toLowerCase();
    final dot = lower.lastIndexOf('.');
    return dot >= 0 ? lower.substring(dot + 1) : '';
  }

  /// Checks if file is a PDF.
  static bool isPdfRecord(FileRecord file) {
    final ext = _extensionOf(file.name);
    return ext == 'pdf' || file.mimeType.toLowerCase() == 'application/pdf';
  }

  /// Checks if file is a text or code document.
  static bool isTextRecord(FileRecord file) {
    final ext = _extensionOf(file.name);
    if (textExtensions.contains(ext)) return true;
    final mime = file.mimeType.toLowerCase();
    return mime.startsWith('text/') ||
        mime == 'application/json' ||
        mime == 'application/xml';
  }

  /// Checks if file is an Office document.
  static bool isOfficeRecord(FileRecord file) {
    final ext = _extensionOf(file.name);
    return officeExtensions.contains(ext);
  }

  /// Checks if file is viewable or supported by the document viewer.
  static bool isDocumentRecord(FileRecord file) {
    return isPdfRecord(file) || isTextRecord(file) || isOfficeRecord(file);
  }

  /// Resolves the dedicated local cache file path for a document.
  Future<File> getCacheTargetFile(FileRecord file) async {
    final tempDir = await getTemporaryDirectory();
    final cacheDir = Directory('${tempDir.path}/document_cache');
    if (!cacheDir.existsSync()) {
      cacheDir.createSync(recursive: true);
    }
    final dot = file.name.lastIndexOf('.');
    final ext = dot >= 0 ? file.name.substring(dot) : '';
    final safeId = sanitizeFileIdForStorage(file.fileId);
    return File('${cacheDir.path}/$safeId$ext');
  }

  /// Evicts cached document bytes/file for [fileId].
  Future<void> evict(String fileId) async {
    _evictionVersions[fileId] = (_evictionVersions[fileId] ?? 0) + 1;
    _inFlightDownloads.remove(fileId);
    _inFlightWebDownloads.remove(fileId);
    _webMemoryCache.remove(fileId);
    if (kIsWeb) return;
    try {
      final tempDir = await getTemporaryDirectory();
      final cacheDir = Directory('${tempDir.path}/document_cache');
      if (!cacheDir.existsSync()) return;
      final safeId = sanitizeFileIdForStorage(fileId);
      for (final entity in cacheDir.listSync().whereType<File>()) {
        if (p.basenameWithoutExtension(entity.path) != safeId) continue;
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    } catch (e) {
      AppLogger.w(
        'Error evicting document cache for $fileId: $e',
        tag: 'DocumentViewerCacheService',
      );
    }
  }

  /// Checks if a document is already cached on disk.
  Future<File?> getCachedFile(FileRecord file) async {
    if (kIsWeb) return null;
    try {
      final cacheFile = await getCacheTargetFile(file);
      if (cacheFile.existsSync() && cacheFile.lengthSync() > 0) {
        try {
          cacheFile.setLastModifiedSync(DateTime.now());
        } catch (_) {}
        return cacheFile;
      }

      if (ServiceLocator.instance.isInitialized) {
        final completedPath =
            ServiceLocator.instance.downloadQueue.getCompletedPath(file.fileId);
        if (completedPath != null) {
          final completed = File(completedPath);
          if (completed.existsSync() && completed.lengthSync() > 0) {
            return completed;
          }
        }
      }
    } catch (e) {
      AppLogger.w(
        'Error checking cached document file: $e',
        tag: 'DocumentViewerCacheService',
      );
    }
    return null;
  }

  /// Downloads or retrieves cached document file.
  Future<File?> getOrDownloadFile(
    FileRecord file, {
    void Function(double progress, String status)? onProgress,
  }) async {
    if (kIsWeb) return null;

    final existing = await getCachedFile(file);
    if (existing != null) {
      onProgress?.call(1.0, 'Ready');
      return existing;
    }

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
          (pct, status) => onProgress?.call(pct, status),
          priority: RequestPriority.immediate,
        );
        if ((_evictionVersions[file.fileId] ?? 0) != version) return null;

        final targetFile = await getCacheTargetFile(file);
        final written = await writeViewerCacheTarget(
          targetFile,
          bytes,
          isCurrent: () => (_evictionVersions[file.fileId] ?? 0) == version,
        );
        if (!written) return null;

        try {
          targetFile.setLastModifiedSync(DateTime.now());
        } catch (_) {}

        await AppCacheManager.instance
            .enforceCacheLimitKeeping(targetFile.path);
        AppCacheManager.instance.notifyCacheChanged();
        AppLogger.i(
          'Cached document ${file.name} (${targetFile.lengthSync()} bytes)',
          tag: 'DocumentViewerCacheService',
        );
        return targetFile;
      } catch (e) {
        AppLogger.w(
          'Failed to download document: $e',
          tag: 'DocumentViewerCacheService',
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

  /// Loads full document bytes from disk cache (native) or network (web).
  Future<Uint8List?> getOrDownloadBytes(
    FileRecord file, {
    void Function(double progress, String status)? onProgress,
  }) async {
    if (!kIsWeb) {
      final cached = await getOrDownloadFile(file, onProgress: onProgress);
      if (cached == null || !cached.existsSync()) return null;
      try {
        return await cached.readAsBytes();
      } catch (e) {
        AppLogger.w(
          'Failed to read cached document bytes: $e',
          tag: 'DocumentViewerCacheService',
        );
        return null;
      }
    }

    final memoryHit = _readWebMemory(file.fileId);
    if (memoryHit != null) {
      onProgress?.call(1.0, 'Ready');
      return memoryHit;
    }
    final inFlight = _inFlightWebDownloads[file.fileId];
    if (inFlight != null) return inFlight;

    final version = _evictionVersions[file.fileId] ?? 0;
    final future = () async {
      try {
        onProgress?.call(0.05, 'Starting…');
        final bytes =
            await ServiceLocator.instance.downloadService.downloadFile(
          file,
          (pct, status) => onProgress?.call(pct, status),
          priority: RequestPriority.immediate,
        );
        if ((_evictionVersions[file.fileId] ?? 0) != version) return null;
        _writeWebMemory(file.fileId, bytes);
        onProgress?.call(1.0, 'Ready');
        return bytes;
      } catch (e) {
        AppLogger.w(
          'Failed to download document on web: $e',
          tag: 'DocumentViewerCacheService',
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

  /// Saves document bytes via the platform save action (browser download on web).
  Future<({bool success, String message})> saveBytesToDevice(
    FileRecord file,
    Uint8List bytes,
  ) async {
    final result = await ServiceLocator.instance.downloadService.saveAndOpen(
      bytes,
      file.name,
    );
    return (success: result.success, message: result.message);
  }

  /// Reads UTF-8 text from cached file with fallback encoding handling.
  Future<String?> readTextContent(File file) async {
    try {
      final bytes = await file.readAsBytes();
      return decodeTextBytes(bytes);
    } catch (e) {
      AppLogger.e(
        'Failed to read text content: $e',
        tag: 'DocumentViewerCacheService',
      );
      return null;
    }
  }

  /// Saves edited text content back to Telegram by re-uploading and removing the old record.
  ///
  /// Ordering is safety-critical: the new file is uploaded and **verified to
  /// exist in Hive** before the old record is deleted, so a failed save can
  /// never leave the user with neither a new nor a previous copy.
  Future<Result<FileRecord>> saveEditedFile(
    FileRecord oldRecord,
    String newContent, {
    void Function(double progress, String status)? onProgress,
  }) async {
    try {
      final encodedBytes = Uint8List.fromList(utf8.encode(newContent));
      final uploadResult =
          await ServiceLocator.instance.uploadService.uploadFile(
        encodedBytes,
        oldRecord.name,
        oldRecord.folderId,
        (progress, status) => onProgress?.call(progress, status),
      );

      if (uploadResult is Failure<Map<String, dynamic>>) {
        return Failure(uploadResult.failure);
      }

      final data = (uploadResult as Success<Map<String, dynamic>>).data;
      final newFileId = data['file_id'] as String? ?? '';
      final newRecord = ServiceLocator.instance.hive.getFile(newFileId);

      // The new upload must be durably indexed before the previous copy is
      // removed. If it is missing, abort and keep the old record intact.
      if (newRecord == null) {
        AppLogger.w(
          'Edited upload $newFileId was not indexed in Hive; keeping ${oldRecord.fileId}',
          tag: 'DocumentViewerCacheService',
        );
        return const Failure<FileRecord>(
          UnknownFailure('Uploaded file could not be indexed.'),
        );
      }

      // 1. Write the edited bytes under the new file id.
      String? savedCachePath;
      if (kIsWeb) {
        _writeWebMemory(newFileId, encodedBytes);
        _webMemoryCache.remove(oldRecord.fileId);
      } else {
        final newCacheFile = await getCacheTargetFile(newRecord);
        await writeViewerCacheTarget(
          newCacheFile,
          encodedBytes,
          isCurrent: () => true,
        );
        savedCachePath = newCacheFile.path;

        // 2. Drop the stale cache entry belonging to the superseded record.
        await _deleteStaleCacheFile(oldRecord, newFileId);
      }

      // 3. Only now is it safe to remove the superseded file (remote + local).
      try {
        await ServiceLocator.instance.fileManager.deleteFile(oldRecord.fileId);
      } catch (e) {
        AppLogger.w(
          'Could not delete superseded file: $e',
          tag: 'DocumentViewerCacheService',
        );
      }

      if (savedCachePath != null) {
        await AppCacheManager.instance.enforceCacheLimitKeeping(savedCachePath);
      } else {
        await AppCacheManager.instance.enforceCacheLimit();
      }
      AppCacheManager.instance.notifyCacheChanged();
      return Success(newRecord);
    } catch (e) {
      AppLogger.e(
        'Save edited file failed: $e',
        tag: 'DocumentViewerCacheService',
      );
      return Failure(UnknownFailure(e.toString()));
    }
  }

  /// Deletes the cached copy of a superseded document, unless the new record
  /// reuses the exact same cache path.
  Future<void> _deleteStaleCacheFile(
    FileRecord oldRecord,
    String newFileId,
  ) async {
    if (kIsWeb || oldRecord.fileId == newFileId) return;
    try {
      final staleFile = await getCacheTargetFile(oldRecord);
      if (staleFile.existsSync()) await staleFile.delete();
    } catch (e) {
      AppLogger.w(
        'Could not delete stale document cache: $e',
        tag: 'DocumentViewerCacheService',
      );
    }
  }
}
