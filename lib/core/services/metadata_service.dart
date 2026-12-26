/*
 * File: metadata_service.dart
 * Description: Component and logic definition for metadata_service.dart in TelStorage.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../constants/app_constants.dart';
import '../models/app_metadata.dart';
import '../models/folder_partition.dart';
import '../utils/app_logger.dart';
import '../utils/secure_storage.dart';
import 'metadata_partition_service.dart';
import 'telegram_service.dart';

/// Manages the pinned .metadata.json on Telegram.
class MetadataService {
  final TelegramService _telegram;
  final MetadataPartitionService _partitionService;
  MetadataPartitionService get partitionService => _partitionService;
  final FlutterSecureStorage _storage;
  // Mutex lock to prevent parallel upload race conditions on metadata index
  Future<void>? _activeLock;
  MetadataService(this._telegram, {FlutterSecureStorage? storage})
      : _storage = storage ?? SecureStorage.instance,
        _partitionService = MetadataPartitionService(_telegram);

  Future<T> _synchronized<T>(Future<T> Function() action) async {
    final previousLock = _activeLock;
    final completer = Completer<void>();
    _activeLock = completer.future;

    if (previousLock != null) {
      await previousLock.catchError((_) {});
    }

    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Fetch current metadata. Works on any device — no prior local state needed.
  Future<AppMetadata> fetch() async {
    AppLogger.d('Fetching metadata...', tag: 'MetadataService');

    // Fast path: we already know the file_id from a previous session
    final cachedFileId =
        await _storage.read(key: AppConstants.keyMetadataFileId);
    if (cachedFileId != null) {
      AppLogger.d('Using cached file_id: $cachedFileId',
          tag: 'MetadataService');
      try {
        return await _downloadMeta(cachedFileId);
      } catch (e) {
        AppLogger.w(
          'Cached metadata file_id invalid ($e), falling back to discovery',
          tag: 'MetadataService',
        );
        await _storage.delete(key: AppConstants.keyMetadataFileId);
      }
    }
    // Slow path: discover via the channel's pinned message
    AppLogger.d('No local cache — checking pinned message...',
        tag: 'MetadataService');
    try {
      final pinnedMsgId = await _telegram.getPinnedMessageId();
      final fileId = await _telegram.getFileIdOfMessage(pinnedMsgId);
      AppLogger.d('Found pinned metadata, file_id: $fileId',
          tag: 'MetadataService');

      // Cache it so next startup is fast
      await _storage.write(key: AppConstants.keyMetadataFileId, value: fileId);
      await _storage.write(
        key: AppConstants.keyMetadataMessageId,
        value: pinnedMsgId.toString(),
      );

      return await _downloadMeta(fileId);
    } catch (e) {
      if (!e.toString().contains('No pinned message found')) rethrow;
      // No pinned message → first-time setup for this channel
      AppLogger.d('No pinned message — first-time setup',
          tag: 'MetadataService');
      final email =
          await _storage.read(key: AppConstants.keyEmail) ?? 'unknown@user.com';
      await initMetadata(email);

      final newFileId =
          await _storage.read(key: AppConstants.keyMetadataFileId);
      return _downloadMeta(newFileId!);
    }
  }

  /// Replace metadata with updated version (upload + pin + delete old).
  Future<void> update(AppMetadata meta) async {
    final oldMsgId = meta.metadataMessageId;
    meta.lastSynced = DateTime.now();

    AppLogger.d('Uploading updated metadata...', tag: 'MetadataService');
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(meta.toJson())));
    final result = await _telegram.uploadBytesWithFileId(
        bytes, AppConstants.metadataFileName);
    final newMsgId = result['message_id'] as int;
    final newFileId = result['file_id'] as String;
    AppLogger.d('Uploaded → message_id: $newMsgId, file_id: $newFileId',
        tag: 'MetadataService');

    // Pin the new message so any device can discover it
    await _telegram.pinMessage(newMsgId);

    // Persist locally
    await _storage.write(
      key: AppConstants.keyMetadataMessageId,
      value: newMsgId.toString(),
    );
    await _storage.write(key: AppConstants.keyMetadataFileId, value: newFileId);

    // Delete old metadata message so it is replaced cleanly
    if (oldMsgId > 0 && oldMsgId != newMsgId) {
      AppLogger.d('Deleting old metadata message: $oldMsgId',
          tag: 'MetadataService');
      try {
        await _telegram.deleteMessage(oldMsgId);
      } catch (e) {
        AppLogger.w('Could not delete old metadata message $oldMsgId: $e',
            tag: 'MetadataService');
      }
    }

    meta.metadataMessageId = newMsgId;
    AppLogger.i('Metadata updated successfully', tag: 'MetadataService');
  }

  /// Add a file to metadata (increment stats + register FileRef for sync).
  Future<void> addFile(AppMetadata meta, Map<String, dynamic> fileData) async {
    await _synchronized(() async {
      final latestMeta = await fetch();
      latestMeta.totalFiles++;
      latestMeta.storageUsedMb += (fileData['size_mb'] as num).toDouble();

      final mimeType = fileData['mime_type'] as String? ?? '';
      final category = _category(mimeType);
      final catStat = latestMeta.categories.putIfAbsent(
        category,
        () => CategoryStat(count: 0, sizeMb: 0.0),
      );
      catStat.count++;
      catStat.sizeMb += (fileData['size_mb'] as num).toDouble();

      final metaFileId = fileData['metadata_file_id'] as String?;
      if (metaFileId != null && metaFileId.isNotEmpty) {
        final ref = FileRef(
          fileId: fileData['file_id'] as String,
          metaFileId: metaFileId,
          name: fileData['name'] as String,
          folderId: fileData['folder_id'] as String?,
          sizeMb: (fileData['size_mb'] as num?)?.toDouble(),
          mimeType: fileData['mime_type'] as String?,
          uploadedAt: fileData['uploaded_at'] as String?,
          chunkCount: fileData['chunk_count'] as int?,
          sha256: fileData['sha256'] as String?,
          metadataMessageId: fileData['metadata_message_id'] as int?,
          thumbnailFileId: fileData['thumbnail_file_id'] as String?,
        );

        final fId = ref.folderId ?? AppConstants.rootFolderPartitionId;
        await _partitionService.saveFileRefsToPartition(latestMeta, fId, [ref]);
        if (ref.folderId != null) {
          for (final f in latestMeta.folders) {
            if (f.id == ref.folderId) f.itemCount++;
          }
        }

        latestMeta.recentFiles
            .removeWhere((f) => f.fileId == fileData['file_id']);
        latestMeta.recentFiles.insert(0, ref);
        if (latestMeta.recentFiles.length > 20) {
          latestMeta.recentFiles = latestMeta.recentFiles.take(20).toList();
        }
      }

      await update(latestMeta);
    });
  }

  /// Add multiple files to metadata in 1 single API call.
  Future<void> addBatchFiles(List<Map<String, dynamic>> filesDataList) async {
    if (filesDataList.isEmpty) return;
    await _synchronized(() async {
      final latestMeta = await fetch();
      final Map<String, List<FileRef>> partitionBatch = {};

      for (final fileData in filesDataList) {
        latestMeta.totalFiles++;
        latestMeta.storageUsedMb += (fileData['size_mb'] as num).toDouble();

        final mimeType = fileData['mime_type'] as String? ?? '';
        final category = _category(mimeType);
        final catStat = latestMeta.categories.putIfAbsent(
          category,
          () => CategoryStat(count: 0, sizeMb: 0.0),
        );
        catStat.count++;
        catStat.sizeMb += (fileData['size_mb'] as num).toDouble();

        final metaFileId = fileData['metadata_file_id'] as String?;
        if (metaFileId != null && metaFileId.isNotEmpty) {
          final ref = FileRef(
            fileId: fileData['file_id'] as String,
            metaFileId: metaFileId,
            name: fileData['name'] as String,
            folderId: fileData['folder_id'] as String?,
            sizeMb: (fileData['size_mb'] as num?)?.toDouble(),
            mimeType: fileData['mime_type'] as String?,
            uploadedAt: fileData['uploaded_at'] as String?,
            chunkCount: fileData['chunk_count'] as int?,
            sha256: fileData['sha256'] as String?,
            metadataMessageId: fileData['metadata_message_id'] as int?,
            thumbnailFileId: fileData['thumbnail_file_id'] as String?,
          );

          final fId = ref.folderId ?? 'root';
          partitionBatch.putIfAbsent(fId, () => []).add(ref);
          if (ref.folderId != null) {
            for (final f in latestMeta.folders) {
              if (f.id == ref.folderId) f.itemCount++;
            }
          }

          latestMeta.recentFiles
              .removeWhere((f) => f.fileId == fileData['file_id']);
          latestMeta.recentFiles.insert(0, ref);
        }
      }

      if (partitionBatch.isNotEmpty) {
        for (final entry in partitionBatch.entries) {
          await _partitionService.saveFileRefsToPartition(
              latestMeta, entry.key, entry.value);
        }
      }

      if (latestMeta.recentFiles.length > 20) {
        latestMeta.recentFiles = latestMeta.recentFiles.take(20).toList();
      }

      await update(latestMeta);
    });
  }

  /// Update an existing FileRef in partitions and recentFiles.
  Future<void> updateFileRef(
    FileRef ref, {
    String? oldFolderId,
    bool folderChanged = false,
  }) async {
    await _synchronized(() async {
      final latestMeta = await fetch();
      final newFolderId = ref.folderId ?? AppConstants.rootFolderPartitionId;
      final previousFolderId = folderChanged
          ? (oldFolderId ?? AppConstants.rootFolderPartitionId)
          : (oldFolderId ?? ref.folderId ?? AppConstants.rootFolderPartitionId);

      if (previousFolderId != newFolderId) {
        await _partitionService.removeFileRefFromPartition(
            latestMeta, previousFolderId, ref.fileId);
        for (final f in latestMeta.folders) {
          if (f.id == previousFolderId && f.itemCount > 0) f.itemCount--;
          if (f.id == newFolderId) f.itemCount++;
        }
      }
      await _partitionService
          .saveFileRefsToPartition(latestMeta, newFolderId, [ref]);

      final idx =
          latestMeta.recentFiles.indexWhere((f) => f.fileId == ref.fileId);
      if (idx != -1) {
        latestMeta.recentFiles[idx] = ref;
      }

      await update(latestMeta);
    });
  }

  /// Add a new FileRef (e.g. from copyFile) updating storage stats and partitions.
  Future<void> addFileRef(FileRef ref, double sizeMb, String mimeType) async {
    await _synchronized(() async {
      final latestMeta = await fetch();
      latestMeta.totalFiles++;
      latestMeta.storageUsedMb += sizeMb;

      final category = _category(mimeType);
      final catStat = latestMeta.categories.putIfAbsent(
        category,
        () => CategoryStat(count: 0, sizeMb: 0.0),
      );
      catStat.count++;
      catStat.sizeMb += sizeMb;

      final fId = ref.folderId ?? 'root';
      await _partitionService.saveFileRefsToPartition(latestMeta, fId, [ref]);
      if (ref.folderId != null) {
        for (final f in latestMeta.folders) {
          if (f.id == ref.folderId) f.itemCount++;
        }
      }

      latestMeta.recentFiles.removeWhere((f) => f.fileId == ref.fileId);
      latestMeta.recentFiles.insert(0, ref);
      if (latestMeta.recentFiles.length > 20) {
        latestMeta.recentFiles = latestMeta.recentFiles.take(20).toList();
      }

      await update(latestMeta);
    });
  }

  /// Remove a file from metadata.
  Future<void> removeFile(
    AppMetadata meta,
    String fileId,
    double sizeMb,
    String mimeType, {
    String? folderId,
  }) async {
    await _synchronized(() async {
      final latestMeta = await fetch();
      latestMeta.totalFiles = (latestMeta.totalFiles - 1).clamp(0, 999999);
      latestMeta.storageUsedMb =
          (latestMeta.storageUsedMb - sizeMb).clamp(0.0, double.infinity);
      latestMeta.recentFiles.removeWhere((f) => f.fileId == fileId);

      final fId = folderId ?? 'root';
      await _partitionService.removeFileRefFromPartition(
          latestMeta, fId, fileId);
      if (folderId != null) {
        for (final f in latestMeta.folders) {
          if (f.id == folderId && f.itemCount > 0) f.itemCount--;
        }
      }

      final catStat = latestMeta.categories[_category(mimeType)];
      if (catStat != null) {
        catStat.count = (catStat.count - 1).clamp(0, 999999);
        catStat.sizeMb = (catStat.sizeMb - sizeMb).clamp(0.0, double.infinity);
      }

      await update(latestMeta);
    });
  }

  /// Fetch a folder's metadata partition on-demand via LRU cache
  Future<FolderPartition?> fetchFolderPartition(String folderId) {
    return _partitionService.fetchFolderPartition(folderId, fetch);
  }

  /// Overwrite partition files with a sanitized list of FileRefs.
  Future<void> updatePartitionFiles(
    AppMetadata meta,
    String folderId,
    List<FileRef> files,
  ) =>
      _partitionService.updatePartitionFiles(meta, folderId, files);

  /// Safely move a file between folders (Append to Dest -> Confirm Write -> Remove from Src)
  Future<void> moveFileBetweenFolders(
    String fileId,
    String srcFolderId,
    String destFolderId,
  ) async {
    await _synchronized(() async {
      final srcPartition = await fetchFolderPartition(srcFolderId);
      final fileRef = srcPartition?.files.firstWhere(
        (f) => f.fileId == fileId,
        orElse: () => throw Exception(
            'File $fileId not found in source partition $srcFolderId'),
      );

      if (fileRef == null) return;

      final destPartition = await fetchFolderPartition(destFolderId) ??
          FolderPartition(folderId: destFolderId, messageId: 0, files: []);

      final updatedDestFiles = List<FileRef>.from(destPartition.files)
        ..removeWhere((f) => f.fileId == fileId)
        ..add(fileRef);

      final appMeta = await fetch();
      await _partitionService.saveFileRefsToPartition(
          appMeta, destFolderId, updatedDestFiles);

      if (srcPartition != null) {
        final updatedSrcFiles = List<FileRef>.from(srcPartition.files)
          ..removeWhere((f) => f.fileId == fileId);
        await _partitionService.saveFileRefsToPartition(
            appMeta, srcFolderId, updatedSrcFiles);
      }

      await update(appMeta);
      AppLogger.i(
          'Safely moved file $fileId from $srcFolderId to $destFolderId',
          tag: 'MetadataService');
    });
  }

  // ── First-time setup ───────────────────────────────────────────────────────

  Future<void> initMetadata(String ownerEmail) async {
    AppLogger.d('Initializing metadata for: $ownerEmail',
        tag: 'MetadataService');

    try {
      final pinnedMsgId = await _telegram.getPinnedMessageId();
      if (pinnedMsgId > 0) {
        final existingFileId = await _telegram.getFileIdOfMessage(pinnedMsgId);
        if (existingFileId.isNotEmpty) {
          AppLogger.i(
              'Found existing pinned metadata message ($pinnedMsgId), adopting file_id: $existingFileId',
              tag: 'MetadataService');
          await _storage.write(
              key: AppConstants.keyMetadataMessageId,
              value: pinnedMsgId.toString());
          await _storage.write(
              key: AppConstants.keyMetadataFileId, value: existingFileId);
          return;
        }
      }
    } catch (e) {
      if (!e.toString().contains('No pinned message found')) rethrow;
      AppLogger.d(
          'No existing pinned message found ($e), proceeding with fresh metadata init...',
          tag: 'MetadataService');
    }

    final meta = AppMetadata(
      owner: ownerEmail,
      storageUsedMb: 0,
      totalFiles: 0,
      metadataMessageId: 0,
      folders: [],
      categories: {
        'images': CategoryStat(count: 0, sizeMb: 0),
        'videos': CategoryStat(count: 0, sizeMb: 0),
        'documents': CategoryStat(count: 0, sizeMb: 0),
        'audio': CategoryStat(count: 0, sizeMb: 0),
        'archives': CategoryStat(count: 0, sizeMb: 0),
        'others': CategoryStat(count: 0, sizeMb: 0),
      },
      lastSynced: DateTime.now(),
    );
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(meta.toJson())));
    final result = await _telegram.uploadBytesWithFileId(
        bytes, AppConstants.metadataFileName);
    final msgId = result['message_id'] as int;
    final fileId = result['file_id'] as String;

    // Unpin old messages and pin the fresh metadata index
    await _telegram.unpinAllMessages();
    await _telegram.pinMessage(msgId);

    await _storage.write(
        key: AppConstants.keyMetadataMessageId, value: msgId.toString());
    await _storage.write(key: AppConstants.keyMetadataFileId, value: fileId);
    AppLogger.i('Initialized — message_id: $msgId, file_id: $fileId',
        tag: 'MetadataService');
  }

  Future<AppMetadata> _downloadMeta(String fileId) async {
    AppLogger.d('Downloading metadata (file_id: $fileId)...',
        tag: 'MetadataService');
    final bytes = await _telegram.downloadByFileId(fileId);
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final meta = AppMetadata.fromJson(json);
    // Restore metadataMessageId from secure storage
    final msgIdStr = await _storage.read(key: 'metadata_message_id');
    meta.metadataMessageId = int.tryParse(msgIdStr ?? '') ?? 0;
    AppLogger.d('Metadata fetched — ${meta.recentFiles.length} recent file(s)',
        tag: 'MetadataService');
    return meta;
  }

  String _category(String mimeType) {
    if (mimeType.startsWith('image/')) return 'images';
    if (mimeType.startsWith('video/')) return 'videos';
    if (mimeType.startsWith('audio/')) return 'audio';
    final isDoc = mimeType == 'application/pdf' ||
        const ['document', 'text', 'sheet', 'presentation']
            .any(mimeType.contains);
    if (isDoc) return 'documents';
    final isArchive =
        const ['zip', 'compressed', 'tar', 'rar', '7z'].any(mimeType.contains);
    return isArchive ? 'archives' : 'others';
  }
}
