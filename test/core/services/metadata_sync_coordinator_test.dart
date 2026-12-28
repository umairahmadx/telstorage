/*
 * File: metadata_sync_coordinator_test.dart
 * Description: Unit tests validating debounced metadata sync, coalesced partition updates, explicit flush, and net-zero burst cancelation.
 */

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/services/metadata_partition_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/metadata_sync_coordinator.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _FakeTelegramService extends TelegramService {}

class _MockMetadataService extends MetadataService {
  AppMetadata currentMeta;
  int updateCallCount = 0;
  int fetchCallCount = 0;

  _MockMetadataService(this.currentMeta) : super(_FakeTelegramService());

  @override
  Future<AppMetadata> fetch() async {
    fetchCallCount++;
    return currentMeta;
  }

  @override
  Future<void> update(AppMetadata meta) async {
    updateCallCount++;
    currentMeta = meta;
  }
}

class _MockPartitionService extends MetadataPartitionService {
  final Map<String, List<FileRef>> partitions = {};
  int saveCallCount = 0;
  int removeCallCount = 0;

  _MockPartitionService() : super(_FakeTelegramService());

  @override
  Future<void> saveFileRefsToPartition(
    AppMetadata meta,
    String folderId,
    List<FileRef> newRefs,
  ) async {
    saveCallCount++;
    final list = partitions.putIfAbsent(folderId, () => []);
    for (final ref in newRefs) {
      list.removeWhere((f) => f.fileId == ref.fileId);
      list.add(ref);
    }
  }

  @override
  Future<void> removeFileRefFromPartition(
    AppMetadata meta,
    String folderId,
    String fileId,
  ) async {
    removeCallCount++;
    final list = partitions[folderId];
    if (list != null) {
      list.removeWhere((f) => f.fileId == fileId);
    }
  }
}

class _FlakyFetchMetadataService extends _MockMetadataService {
  bool Function() shouldFail;
  bool fetchedOnceWithFailure = false;
  _FlakyFetchMetadataService(super.currentMeta, this.shouldFail);

  @override
  Future<AppMetadata> fetch() async {
    if (shouldFail()) {
      fetchedOnceWithFailure = true;
      throw Exception('transient fetch failure');
    }
    return super.fetch();
  }
}

class _FlakyUpdateMetadataService extends _MockMetadataService {
  bool shouldFail;
  _FlakyUpdateMetadataService(super.currentMeta, this.shouldFail);

  @override
  Future<AppMetadata> fetch() async {
    fetchCallCount++;
    final copy =
        jsonDecode(jsonEncode(currentMeta.toJson())) as Map<String, dynamic>;
    return AppMetadata.fromJson(copy);
  }

  @override
  Future<void> update(AppMetadata meta) async {
    if (shouldFail) throw Exception('transient update failure');
    return super.update(meta);
  }
}

class _GatedFailFetchMetadataService extends _MockMetadataService {
  _GatedFailFetchMetadataService(super.currentMeta);

  final Completer<void> fetchStarted = Completer<void>();
  final Completer<void> fetchGate = Completer<void>();
  bool shouldFail = true;

  @override
  Future<AppMetadata> fetch() async {
    fetchCallCount++;
    if (!fetchStarted.isCompleted) fetchStarted.complete();
    await fetchGate.future;
    if (shouldFail) throw Exception('transient fetch failure');
    return currentMeta;
  }

  @override
  Future<void> update(AppMetadata meta) async {
    if (shouldFail) throw Exception('transient update failure');
    return super.update(meta);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppMetadata initialMeta;
  late _MockMetadataService mockMetadataService;
  late _MockPartitionService mockPartitionService;
  late MetadataSyncCoordinator coordinator;

  setUp(() {
    initialMeta = AppMetadata(
      owner: 'test_owner',
      storageUsedMb: 0.0,
      totalFiles: 0,
      metadataMessageId: 1,
      folders: [],
      recentFiles: [],
      folderPartitionsMap: {},
      categories: {},
      lastSynced: DateTime.now(),
    );
    mockMetadataService = _MockMetadataService(initialMeta);
    mockPartitionService = _MockPartitionService();
    coordinator = MetadataSyncCoordinator(
      mockMetadataService,
      mockPartitionService,
      debounceDuration: const Duration(milliseconds: 100),
    );
  });

  tearDown(() {
    coordinator.dispose();
  });

  group('MetadataSyncCoordinator Tests', () {
    test(
        'TC-01: Rapid consecutive additions coalesce into 1 partition write and 1 metadata update upon flush',
        () async {
      final file1 = {
        'file_id': 'f1',
        'name': 'file1.txt',
        'metadata_file_id': 'm1',
        'size_mb': 2.0,
        'mime_type': 'text/plain',
        'uploaded_at': DateTime.now().toIso8601String(),
        'chunk_count': 1,
        'sha256': 'hash1',
      };
      final file2 = {
        'file_id': 'f2',
        'name': 'file2.png',
        'metadata_file_id': 'm2',
        'size_mb': 5.0,
        'mime_type': 'image/png',
        'uploaded_at': DateTime.now().toIso8601String(),
        'chunk_count': 1,
        'sha256': 'hash2',
      };
      final file3 = {
        'file_id': 'f3',
        'name': 'file3.pdf',
        'metadata_file_id': 'm3',
        'size_mb': 3.0,
        'mime_type': 'application/pdf',
        'uploaded_at': DateTime.now().toIso8601String(),
        'chunk_count': 1,
        'sha256': 'hash3',
      };

      coordinator.enqueueAddFile(file1, debounce: false);
      coordinator.enqueueAddFile(file2, debounce: false);
      coordinator.enqueueAddFile(file3, debounce: false);

      expect(coordinator.hasPending, isTrue);
      expect(coordinator.pendingCount, equals(3));
      expect(mockMetadataService.updateCallCount, equals(0));
      expect(mockPartitionService.saveCallCount, equals(0));

      await coordinator.flush();

      expect(coordinator.hasPending, isFalse);
      expect(mockMetadataService.updateCallCount, equals(1));
      // All 3 files are in root partition, so exactly 1 partition save
      expect(mockPartitionService.saveCallCount, equals(1));
      expect(mockMetadataService.currentMeta.totalFiles, equals(3));
      expect(mockMetadataService.currentMeta.storageUsedMb, equals(10.0));
      expect(
          mockPartitionService
              .partitions[AppConstants.rootFolderPartitionId]?.length,
          equals(3));
    });

    test(
        'TC-02: Debounce timer automatically triggers flush after duration expires',
        () async {
      final file1 = {
        'file_id': 'f_auto',
        'name': 'auto.txt',
        'metadata_file_id': 'm_auto',
        'size_mb': 1.0,
        'mime_type': 'text/plain',
        'uploaded_at': DateTime.now().toIso8601String(),
      };

      coordinator.enqueueAddFile(file1, debounce: true);
      expect(coordinator.hasPending, isTrue);
      expect(mockMetadataService.updateCallCount, equals(0));

      // Wait for debounce timer to expire
      await Future.delayed(const Duration(milliseconds: 150));

      expect(coordinator.hasPending, isFalse);
      expect(mockMetadataService.updateCallCount, equals(1));
      expect(mockPartitionService.saveCallCount, equals(1));
      expect(mockMetadataService.currentMeta.totalFiles, equals(1));
    });

    test(
        'TC-03: Removals and additions across different folders batch into respective partitions',
        () async {
      // Pre-populate partition 'work_folder' with an existing file
      final existingWorkRef = FileRef(
        fileId: 'work_old',
        metaFileId: 'meta_old',
        name: 'old_doc.pdf',
        folderId: 'work_folder',
        sizeMb: 4.0,
        mimeType: 'application/pdf',
      );
      mockPartitionService.partitions['work_folder'] = [existingWorkRef];
      mockMetadataService.currentMeta.totalFiles = 1;
      mockMetadataService.currentMeta.storageUsedMb = 4.0;

      // Enqueue removal from 'work_folder'
      coordinator.enqueueRemoveFile(
        'work_old',
        4.0,
        'application/pdf',
        folderId: 'work_folder',
        debounce: false,
      );

      // Enqueue addition to 'photos_folder'
      final newPhoto = {
        'file_id': 'photo_1',
        'name': 'sunset.jpg',
        'metadata_file_id': 'meta_p1',
        'folder_id': 'photos_folder',
        'size_mb': 6.0,
        'mime_type': 'image/jpeg',
      };
      coordinator.enqueueAddFile(newPhoto, debounce: false);

      await coordinator.flush();

      expect(mockMetadataService.updateCallCount, equals(1));
      expect(mockPartitionService.removeCallCount, equals(1));
      expect(mockPartitionService.saveCallCount, equals(1));
      expect(mockPartitionService.partitions['work_folder']?.isEmpty, isTrue);
      expect(
          mockPartitionService.partitions['photos_folder']?.length, equals(1));
      expect(mockMetadataService.currentMeta.totalFiles, equals(1));
      expect(mockMetadataService.currentMeta.storageUsedMb, equals(6.0));
    });

    test(
        'TC-04: Adding and removing the same file before flush cancels out (net-zero remote traffic)',
        () async {
      final transientFile = {
        'file_id': 'transient_01',
        'name': 'transient.tmp',
        'metadata_file_id': 'm_trans',
        'size_mb': 15.0,
        'mime_type': 'application/octet-stream',
      };

      coordinator.enqueueAddFile(transientFile, debounce: false);
      expect(coordinator.hasPending, isTrue);

      coordinator.enqueueRemoveFile(
        'transient_01',
        15.0,
        'application/octet-stream',
        debounce: false,
      );

      expect(coordinator.hasPending, isFalse);
      expect(coordinator.pendingCount, equals(0));

      await coordinator.flush();

      // Zero remote API calls made!
      expect(mockMetadataService.updateCallCount, equals(0));
      expect(mockPartitionService.saveCallCount, equals(0));
      expect(mockPartitionService.removeCallCount, equals(0));
    });

    test('TC-06: rename/move before flush folds into the pending addition',
        () async {
      mockMetadataService.currentMeta.folders.addAll([
        Folder(
          id: 'folder_a',
          name: 'A',
          createdAt: DateTime.now(),
        ),
        Folder(
          id: 'folder_b',
          name: 'B',
          createdAt: DateTime.now(),
        ),
      ]);
      coordinator.enqueueAddFile(
        {
          'file_id': 'fresh_file',
          'name': 'draft.txt',
          'folder_id': 'folder_a',
          'metadata_file_id': 'meta_fresh',
          'size_mb': 1.5,
          'mime_type': 'text/plain',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        debounce: false,
      );
      coordinator.enqueueUpdateFileRef(
        FileRef(
          fileId: 'fresh_file',
          metaFileId: 'meta_fresh_renamed',
          name: 'final.txt',
          folderId: 'folder_b',
          sizeMb: 1.5,
          mimeType: 'text/plain',
        ),
        oldFolderId: 'folder_a',
        folderChanged: true,
        debounce: false,
      );

      await coordinator.flush();

      expect(mockMetadataService.updateCallCount, equals(1));
      expect(mockPartitionService.saveCallCount, equals(1));
      expect(mockPartitionService.removeCallCount, equals(0));
      expect(mockPartitionService.partitions['folder_a'], isNull);
      final savedRef = mockPartitionService.partitions['folder_b']!
          .firstWhere((ref) => ref.fileId == 'fresh_file');
      expect(savedRef.name, equals('final.txt'));
      expect(savedRef.metaFileId, equals('meta_fresh_renamed'));
      final recent = mockMetadataService.currentMeta.recentFiles
          .firstWhere((ref) => ref.fileId == 'fresh_file');
      expect(recent.name, equals('final.txt'));
      expect(recent.folderId, equals('folder_b'));
    });

    test(
        'TC-08: remove after pending move deletes from the original source folder',
        () async {
      final oldRef = FileRef(
        fileId: 'move_delete_file',
        metaFileId: 'meta_move_delete',
        name: 'contract.pdf',
        folderId: 'folder_a',
        sizeMb: 2.0,
        mimeType: 'application/pdf',
      );
      mockPartitionService.partitions['folder_a'] = [oldRef];
      final movedRef = FileRef(
        fileId: 'move_delete_file',
        metaFileId: 'meta_move_delete_2',
        name: 'contract.pdf',
        folderId: 'folder_b',
        sizeMb: 2.0,
        mimeType: 'application/pdf',
      );
      coordinator.enqueueUpdateFileRef(
        movedRef,
        oldFolderId: 'folder_a',
        folderChanged: true,
        debounce: false,
      );
      coordinator.enqueueRemoveFile(
        'move_delete_file',
        2.0,
        'application/pdf',
        folderId: 'folder_b',
        debounce: false,
      );

      await coordinator.flush();

      expect(
        mockPartitionService.partitions['folder_a'],
        isNot(contains(
            predicate<FileRef>((ref) => ref.fileId == 'move_delete_file'))),
      );
      expect(
        mockPartitionService.partitions['folder_b'],
        isNull,
      );
    });

    test(
        'TC-06b: coalescing a move then rename preserves the original source folder',
        () async {
      final now = DateTime.now();
      mockMetadataService.currentMeta.folders.addAll([
        Folder(
          id: 'folder_a',
          name: 'A',
          createdAt: now,
          itemCount: 1,
        ),
        Folder(
          id: 'folder_b',
          name: 'B',
          createdAt: now,
        ),
      ]);
      final originalRef = FileRef(
        fileId: 'moved_file',
        metaFileId: 'meta_old',
        name: 'old.txt',
        folderId: 'folder_a',
        sizeMb: 1.0,
        mimeType: 'text/plain',
        uploadedAt: now.toIso8601String(),
      );
      mockMetadataService.currentMeta.totalFiles = 1;
      mockMetadataService.currentMeta.storageUsedMb = 1.0;
      mockMetadataService.currentMeta.recentFiles.add(originalRef);
      mockPartitionService.partitions['folder_a'] = [originalRef];

      coordinator.enqueueUpdateFileRef(
        FileRef(
          fileId: 'moved_file',
          metaFileId: 'meta_moved',
          name: 'old.txt',
          folderId: 'folder_b',
          sizeMb: 1.0,
          mimeType: 'text/plain',
          uploadedAt: now.toIso8601String(),
        ),
        oldFolderId: 'folder_a',
        folderChanged: true,
        debounce: false,
      );
      coordinator.enqueueUpdateFileRef(
        FileRef(
          fileId: 'moved_file',
          metaFileId: 'meta_moved',
          name: 'renamed.txt',
          folderId: 'folder_b',
          sizeMb: 1.0,
          mimeType: 'text/plain',
          uploadedAt: now.toIso8601String(),
        ),
        debounce: false,
      );

      await coordinator.flush();

      expect(mockPartitionService.removeCallCount, equals(1));
      expect(mockPartitionService.partitions['folder_a'], isEmpty);
      final movedRef = mockPartitionService.partitions['folder_b']!
          .firstWhere((ref) => ref.fileId == 'moved_file');
      expect(movedRef.name, equals('renamed.txt'));
      final folderA = mockMetadataService.currentMeta.folders
          .firstWhere((folder) => folder.id == 'folder_a');
      final folderB = mockMetadataService.currentMeta.folders
          .firstWhere((folder) => folder.id == 'folder_b');
      expect(folderA.itemCount, equals(0));
      expect(folderB.itemCount, equals(1));
      final recent = mockMetadataService.currentMeta.recentFiles
          .firstWhere((ref) => ref.fileId == 'moved_file');
      expect(recent.name, equals('renamed.txt'));
      expect(recent.folderId, equals('folder_b'));
    });

    test('TC-07: additions use canonical metadata category buckets', () async {
      final files = [
        {
          'file_id': 'archive_file',
          'name': 'backup.zip',
          'metadata_file_id': 'm_archive',
          'size_mb': 4.0,
          'mime_type': 'application/zip',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        {
          'file_id': 'sheet_file',
          'name': 'budget.xlsx',
          'metadata_file_id': 'm_sheet',
          'size_mb': 2.0,
          'mime_type':
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        {
          'file_id': 'binary_file',
          'name': 'blob.bin',
          'metadata_file_id': 'm_binary',
          'size_mb': 1.0,
          'mime_type': 'application/octet-stream',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
      ];
      for (final file in files) {
        coordinator.enqueueAddFile(file, debounce: false);
      }

      await coordinator.flush();

      final categories = mockMetadataService.currentMeta.categories;
      expect(categories.containsKey('other'), isFalse);
      expect(categories['archives']!.count, equals(1));
      expect(categories['archives']!.sizeMb, equals(4.0));
      expect(categories['documents']!.count, equals(1));
      expect(categories['documents']!.sizeMb, equals(2.0));
      expect(categories['others']!.count, equals(1));
      expect(categories['others']!.sizeMb, equals(1.0));
    });

    test('TC-08: failed flush restores pending additions for retry', () async {
      var failFetch = true;
      final metadata = _FlakyFetchMetadataService(
        mockMetadataService.currentMeta,
        () => failFetch,
      );
      final retryCoordinator = MetadataSyncCoordinator(
        metadata,
        mockPartitionService,
        debounceDuration: const Duration(milliseconds: 100),
      );
      addTearDown(retryCoordinator.dispose);

      retryCoordinator.enqueueAddFile(
        {
          'file_id': 'retry_file',
          'name': 'retry.txt',
          'metadata_file_id': 'meta_retry',
          'size_mb': 1.0,
          'mime_type': 'text/plain',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        debounce: false,
      );

      await expectLater(retryCoordinator.flush(), throwsA(isA<Exception>()));
      expect(retryCoordinator.hasPending, isTrue);
      expect(metadata.updateCallCount, equals(0));

      failFetch = false;
      await retryCoordinator.flush();

      expect(retryCoordinator.hasPending, isFalse);
      expect(metadata.updateCallCount, equals(1));
      expect(metadata.currentMeta.totalFiles, equals(1));
      expect(
        mockPartitionService
            .partitions[AppConstants.rootFolderPartitionId]?.single.fileId,
        equals('retry_file'),
      );
    });

    test('debounced failed flush retries automatically until it succeeds',
        () async {
      var failFetch = true;
      final metadata = _FlakyFetchMetadataService(
        mockMetadataService.currentMeta,
        () => failFetch,
      );
      final retryCoordinator = MetadataSyncCoordinator(
        metadata,
        mockPartitionService,
        debounceDuration: const Duration(milliseconds: 25),
      );
      addTearDown(retryCoordinator.dispose);

      retryCoordinator.enqueueAddFile(
        {
          'file_id': 'auto_retry_file',
          'name': 'auto_retry.txt',
          'metadata_file_id': 'meta_auto_retry',
          'size_mb': 1.0,
          'mime_type': 'text/plain',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
      );

      for (var i = 0; i < 20 && !metadata.fetchedOnceWithFailure; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(metadata.fetchedOnceWithFailure, isTrue);
      expect(retryCoordinator.hasPending, isTrue);

      failFetch = false;
      for (var i = 0; i < 100 && metadata.updateCallCount == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      expect(metadata.updateCallCount, equals(1));
      expect(retryCoordinator.hasPending, isFalse);
      expect(metadata.currentMeta.totalFiles, equals(1));
    });

    test('TC-09: failed metadata update restores pending additions for retry',
        () async {
      final metadata = _FlakyUpdateMetadataService(
        mockMetadataService.currentMeta,
        true,
      );
      final retryCoordinator = MetadataSyncCoordinator(
        metadata,
        mockPartitionService,
        debounceDuration: const Duration(milliseconds: 100),
      );
      addTearDown(retryCoordinator.dispose);

      retryCoordinator.enqueueAddFile(
        {
          'file_id': 'retry_update_file',
          'name': 'retry-update.txt',
          'metadata_file_id': 'meta_retry_update',
          'size_mb': 2.0,
          'mime_type': 'text/plain',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        debounce: false,
      );

      await expectLater(retryCoordinator.flush(), throwsA(isA<Exception>()));
      expect(retryCoordinator.hasPending, isTrue);
      expect(metadata.currentMeta.totalFiles, equals(0));

      metadata.shouldFail = false;
      await retryCoordinator.flush();

      expect(retryCoordinator.hasPending, isFalse);
      expect(metadata.updateCallCount, equals(1));
      expect(metadata.currentMeta.totalFiles, equals(1));
      expect(metadata.currentMeta.storageUsedMb, equals(2.0));
      expect(
        mockPartitionService.partitions[AppConstants.rootFolderPartitionId]
            ?.where((ref) => ref.fileId == 'retry_update_file')
            .length,
        equals(1),
      );
    });

    test(
        'failed flush keeps pending addition when a newer update arrives in flight',
        () async {
      final metadata = _GatedFailFetchMetadataService(initialMeta);
      final retryCoordinator = MetadataSyncCoordinator(
        metadata,
        mockPartitionService,
        debounceDuration: const Duration(milliseconds: 100),
      );
      addTearDown(retryCoordinator.dispose);

      retryCoordinator.enqueueAddFile(
        {
          'file_id': 'inflight_add',
          'name': 'old.txt',
          'metadata_file_id': 'meta_old',
          'size_mb': 2.0,
          'mime_type': 'text/plain',
          'uploaded_at': DateTime.now().toIso8601String(),
        },
        debounce: false,
      );

      final firstFlush = retryCoordinator.flush();
      await metadata.fetchStarted.future;
      retryCoordinator.enqueueUpdateFileRef(
        FileRef(
          fileId: 'inflight_add',
          metaFileId: 'meta_new',
          name: 'renamed.txt',
          folderId: 'dest_folder',
          sizeMb: 2.0,
          mimeType: 'text/plain',
        ),
        debounce: false,
      );
      metadata.fetchGate.complete();
      await expectLater(firstFlush, throwsA(isA<Exception>()));
      expect(retryCoordinator.hasPending, isTrue);

      metadata.shouldFail = false;
      await retryCoordinator.flush();

      expect(retryCoordinator.hasPending, isFalse);
      expect(metadata.updateCallCount, equals(1));
      expect(metadata.currentMeta.totalFiles, equals(1));
      expect(metadata.currentMeta.storageUsedMb, equals(2.0));
      final ref = mockPartitionService.partitions['dest_folder']?.single;
      expect(ref?.fileId, equals('inflight_add'));
      expect(ref?.name, equals('renamed.txt'));
      expect(ref?.metaFileId, equals('meta_new'));
      final rootRefs =
          mockPartitionService.partitions[AppConstants.rootFolderPartitionId] ??
              const [];
      expect(
        rootRefs.where((entry) => entry.fileId == 'inflight_add'),
        isEmpty,
      );
    });

    test(
        'TC-05: Updates (moves/renames) are coalesced into destination and source partitions',
        () async {
      final movedRef = FileRef(
        fileId: 'moved_file_01',
        metaFileId: 'meta_moved',
        name: 'moved_contract.pdf',
        folderId: 'dest_folder',
        sizeMb: 2.0,
        mimeType: 'application/pdf',
      );

      coordinator.enqueueUpdateFileRef(
        movedRef,
        oldFolderId: 'source_folder',
        folderChanged: true,
        debounce: false,
      );

      await coordinator.flush();

      expect(mockMetadataService.updateCallCount, equals(1));
      expect(mockPartitionService.removeCallCount, equals(1));
      expect(mockPartitionService.saveCallCount, equals(1));
      expect(mockPartitionService.partitions['dest_folder']?.first.fileId,
          equals('moved_file_01'));
    });
  });
}
