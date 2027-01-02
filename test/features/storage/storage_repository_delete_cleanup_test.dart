/*
 * File: storage_repository_delete_cleanup_test.dart
 * Description: Regression tests ensuring deleting files awaits local cache
 * cleanup and continues evicting remaining caches when one cache fails.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/chunk_resume_service.dart';
import 'package:telstorage/core/services/deleted_file_cache_cleanup.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/sync_queue_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FakeHive extends Fake implements HiveService {
  final Map<String, FileRecord> records = {};
  final List<String> deletedFiles = [];

  @override
  FileRecord? getFile(String fileId) => records[fileId];

  @override
  List<FileRecord> get allFiles => records.values.toList();

  @override
  List<FolderRecord> subfolders(String? parentId) => const [];

  @override
  Future<void> deleteFile(String fileId) async {
    deletedFiles.add(fileId);
    records.remove(fileId);
  }

  @override
  Future<void> deleteFolder(String folderId) async {}

  @override
  Future<void> removeFolderPartitionMessageId(String folderId) async {}
}

class _FakeFileManager extends Fake implements FileManagerService {}

class _FakeMetadataService extends Fake implements MetadataService {}

class _NoopSyncQueue extends Fake implements SyncQueueService {
  @override
  Future<void> processQueue({bool force = false}) async {}
}

class _SlowThumbnailRepository extends Fake implements ThumbnailRepository {
  final evicted = Completer<void>();

  @override
  Future<void> evict(String fileId) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    if (!evicted.isCompleted) evicted.complete();
  }
}

class _ThrowingThumbnailRepository extends Fake implements ThumbnailRepository {
  @override
  Future<void> evict(String fileId) async {
    throw StateError('thumbnail cache unavailable');
  }
}

class _RecordingDownloadQueue extends Fake implements DownloadQueueService {
  final deleted = <String>[];

  @override
  Future<void> deleteJobAndLocalFile(String fileId) async {
    deleted.add(fileId);
  }
}

FileRecord _file(String fileId, String hash) => FileRecord(
      fileId: fileId,
      name: '$fileId.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      metadataMessageId: 1,
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: hash,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('storage_delete_cleanup_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(PendingActionAdapter());
    }
    await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
    ServiceLocator.instance.setInitializedForTesting(false);
    ServiceLocator.instance.setSyncQueueForTesting(_NoopSyncQueue());
  });

  tearDown(() async {
    ServiceLocator.instance.setInitializedForTesting(false);
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('deleteFile awaits thumbnail eviction before completing', () async {
    ServiceLocator.instance.setInitializedForTesting(true);
    final thumbnail = _SlowThumbnailRepository();
    ServiceLocator.instance.setThumbnailRepositoryForTesting(thumbnail);
    final queue = _RecordingDownloadQueue();
    ServiceLocator.instance.setDownloadQueueForTesting(queue);
    final file = _file('slow_evict_file', 'slow_hash');
    final hive = _FakeHive()..records[file.fileId] = file;
    final repo = StorageRepository(
      hive,
      _FakeFileManager(),
      _FakeMetadataService(),
    );

    await repo.deleteFile(file.fileId);

    expect(hive.deletedFiles, contains(file.fileId));
    expect(
      thumbnail.evicted.isCompleted,
      isTrue,
      reason: 'deleteFile must await thumbnail eviction before returning',
    );
    expect(queue.deleted, contains(file.fileId));
  });

  test('cache cleanup continues clearing other caches after a failure',
      () async {
    ServiceLocator.instance.setInitializedForTesting(true);
    ServiceLocator.instance
        .setThumbnailRepositoryForTesting(_ThrowingThumbnailRepository());
    final queue = _RecordingDownloadQueue();
    ServiceLocator.instance.setDownloadQueueForTesting(queue);
    final chunkBox = await Hive.openBox(AppConstants.uploadChunksBox);
    await chunkBox.put('chunks_fail_hash', 'chunk-data');
    await chunkBox.put('thumb_fail_hash', 'thumb-id');
    await chunkBox.put('thumb_msg_fail_hash', 77);

    await cleanupDeletedFileLocalState(
      'failing_cleanup_file',
      sha256Hash: 'fail_hash',
    );

    expect(chunkBox.get('chunks_fail_hash'), isNull);
    expect(chunkBox.get('thumb_fail_hash'), isNull);
    expect(chunkBox.get('thumb_msg_fail_hash'), isNull);
    expect(queue.deleted, contains('failing_cleanup_file'));
    expect(
      ChunkResumeService.instance.getUploadedChunks('fail_hash'),
      isEmpty,
    );
  });
}
