/*
 * File: storage_reconciler_shared_payload_test.dart
 * Description: Regression tests ensuring storage reconciliation does not purge remote metadata/chunks shared with surviving local files.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_partition.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/storage_reconciler.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _ReconcileTelegram extends TelegramService {
  final List<int> deletedMessageIds = [];
  String metadataJson = '{"chunks": []}';
  bool failMetadata = false;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    if (failMetadata) throw StateError('metadata fetch failed');
    return Uint8List.fromList(utf8.encode(metadataJson));
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds);
  }
}

class _ReconcileMetadata extends MetadataService {
  AppMetadata meta;
  final Map<String, FolderPartition> partitions;
  final List<List<FileRef>> updatedPartitions = [];

  _ReconcileMetadata(
    this.meta,
    this.partitions,
    TelegramService telegram,
  ) : super(telegram);

  @override
  Future<AppMetadata> fetch() async => meta;

  @override
  Future<FolderPartition?> fetchFolderPartition(String folderId) async =>
      partitions[folderId];

  @override
  Future<void> updatePartitionFiles(
    AppMetadata meta,
    String folderId,
    List<FileRef> files,
  ) async {
    updatedPartitions.add(List<FileRef>.from(files));
  }

  @override
  Future<void> update(AppMetadata meta) async {
    this.meta = meta;
  }
}

FileRecord _localFile({
  required String id,
  required int metadataMessageId,
  required String metadataFileId,
  required String sha256,
}) {
  return FileRecord(
    fileId: id,
    name: '$id.bin',
    metadataMessageId: metadataMessageId,
    metadataFileId: metadataFileId,
    sizeMb: 1,
    mimeType: 'application/octet-stream',
    uploadedAt: DateTime(2026),
    chunkCount: 1,
    sha256Hash: sha256,
  );
}

FileRef _orphanRef({
  String id = 'orphan',
  required int metadataMessageId,
  required String metadataFileId,
  String? sha256,
}) {
  return FileRef(
    fileId: id,
    metaFileId: metadataFileId,
    name: '$id.bin',
    metadataMessageId: metadataMessageId,
    sizeMb: 1,
    sha256: sha256,
  );
}

AppMetadata _metadata() => AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 1,
      totalFiles: 1,
      metadataMessageId: 1,
      folders: <Folder>[],
      folderPartitionsMap: {
        AppConstants.rootFolderPartitionId: 100,
      },
      recentFiles: <FileRef>[],
      categories: <String, CategoryStat>{},
      lastSynced: DateTime(2026),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late Box<FolderRecord> foldersBox;
  late Box<PendingAction> pendingBox;
  late _ReconcileTelegram telegram;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storage_reconcile_');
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
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    foldersBox = await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    pendingBox =
        await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
    await pendingBox.clear();
    telegram = _ReconcileTelegram();
    Connectivity.mockConnectionStatus = true;
  });

  tearDown(() async {
    Connectivity.mockConnectionStatus = null;
    await filesBox.close();
    await foldersBox.close();
    await pendingBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('dedupe-linked orphan keeps shared metadata and chunks', () async {
    await HiveService.instance.saveFile(_localFile(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    ));
    final meta = _metadata();
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: [
            _orphanRef(
              metadataMessageId: 50,
              metadataFileId: 'shared_meta',
              sha256: 'same_hash',
            ),
          ],
        ),
      },
      telegram,
    );
    telegram.metadataJson = jsonEncode({
      'chunks': [
        {'message_id': 70}
      ],
      'thumbnail_message_id': 71
    });

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    await reconciler.reconcileAndCleanRemoteStorage();

    expect(telegram.deletedMessageIds, isEmpty);
    expect(metadata.updatedPartitions.single, isEmpty);
  });

  test('removes an empty orphan folder partition and its catalog entry',
      () async {
    final meta = _metadata();
    meta.folderPartitionsMap['orphan-folder'] = 200;
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: const [],
        ),
        'orphan-folder': FolderPartition(
          folderId: 'orphan-folder',
          messageId: 200,
          files: const [],
        ),
      },
      telegram,
    );

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    final report = await reconciler.reconcileAndCleanRemoteStorage();

    expect(telegram.deletedMessageIds, equals([200]));
    expect(meta.folderPartitionsMap.containsKey('orphan-folder'), isFalse);
    expect(report.partitionsCleaned, equals(1));
  });

  test('pending folder deletion protects nested partitions and snapshots',
      () async {
    await pendingBox.put(
      'delete-parent',
      PendingAction(
        id: 'delete-parent',
        actionType: AppConstants.actionDeleteFolder,
        payload: {
          'folderId': 'parent-folder',
          'folderIds': ['parent-folder', 'child-folder'],
          'fileSnapshots': [
            {'fileId': 'snapshot-file'},
          ],
        },
        timestamp: DateTime(2026),
      ),
    );
    final meta = _metadata();
    meta.folderPartitionsMap['parent-folder'] = 200;
    meta.folderPartitionsMap['child-folder'] = 210;
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: const [],
        ),
        'parent-folder': FolderPartition(
          folderId: 'parent-folder',
          messageId: 200,
          files: const [],
        ),
        'child-folder': FolderPartition(
          folderId: 'child-folder',
          messageId: 210,
          files: [
            _orphanRef(
              id: 'snapshot-file',
              metadataMessageId: 60,
              metadataFileId: 'snapshot_meta',
            ),
          ],
        ),
      },
      telegram,
    );

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    final report = await reconciler.reconcileAndCleanRemoteStorage();

    expect(telegram.deletedMessageIds, isEmpty);
    expect(metadata.updatedPartitions, isEmpty);
    expect(meta.folderPartitionsMap['child-folder'], equals(210));
    expect(report.partitionsCleaned, equals(0));
    expect(report.orphanedFilesCleaned, equals(0));
  });

  test('pending folder creation protects its remote partition', () async {
    await pendingBox.put(
      'create-folder',
      PendingAction(
        id: 'create-folder',
        actionType: AppConstants.actionCreateFolder,
        payload: {'id': 'new-folder', 'name': 'New', 'parentId': null},
        timestamp: DateTime(2026),
      ),
    );
    final meta = _metadata();
    meta.folderPartitionsMap['new-folder'] = 220;
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: const [],
        ),
        'new-folder': FolderPartition(
          folderId: 'new-folder',
          messageId: 220,
          files: const [],
        ),
      },
      telegram,
    );

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    await reconciler.reconcileAndCleanRemoteStorage();

    expect(telegram.deletedMessageIds, isEmpty);
    expect(meta.folderPartitionsMap['new-folder'], equals(220));
  });

  test('copy orphan removes its metadata but keeps shared chunks', () async {
    await HiveService.instance.saveFile(_localFile(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'original_meta',
      sha256: 'same_hash',
    ));
    final meta = _metadata();
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: [
            _orphanRef(
              metadataMessageId: 60,
              metadataFileId: 'copy_meta',
              sha256: null,
            ),
          ],
        ),
      },
      telegram,
    );
    telegram.metadataJson = jsonEncode({
      'sha256': 'same_hash',
      'chunks': [
        {'message_id': 70}
      ],
      'thumbnail_message_id': 71,
    });

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    await reconciler.reconcileAndCleanRemoteStorage();

    expect(telegram.deletedMessageIds, equals([60]));
  });

  test('orphan purge decrements category counts and sizes', () async {
    final meta = _metadata();
    meta.totalFiles = 2;
    meta.storageUsedMb = 5.0;
    meta.categories = {
      'images': CategoryStat(count: 1, sizeMb: 2.0),
      'videos': CategoryStat(count: 1, sizeMb: 3.0),
    };
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: [
            FileRef(
              fileId: 'orphan-image',
              metaFileId: 'orphan-image-meta',
              name: 'photo.jpg',
              metadataMessageId: 60,
              sizeMb: 2.0,
              mimeType: 'image/jpeg',
            ),
            FileRef(
              fileId: 'orphan-video',
              metaFileId: 'orphan-video-meta',
              name: 'clip.mp4',
              metadataMessageId: 61,
              sizeMb: 3.0,
              mimeType: 'video/mp4',
            ),
          ],
        ),
      },
      telegram,
    );

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    await reconciler.reconcileAndCleanRemoteStorage();

    expect(meta.totalFiles, equals(0));
    expect(meta.storageUsedMb, equals(0.0));
    expect(meta.categories['images']!.count, equals(0));
    expect(meta.categories['images']!.sizeMb, equals(0.0));
    expect(meta.categories['videos']!.count, equals(0));
    expect(meta.categories['videos']!.sizeMb, equals(0.0));
  });

  test('keeps orphan ref when chunk metadata cannot be fetched', () async {
    final meta = _metadata();
    meta.categories = {
      'others': CategoryStat(count: 1, sizeMb: 1.0),
    };
    final metadata = _ReconcileMetadata(
      meta,
      {
        AppConstants.rootFolderPartitionId: FolderPartition(
          folderId: AppConstants.rootFolderPartitionId,
          messageId: 100,
          files: [
            _orphanRef(
              metadataMessageId: 60,
              metadataFileId: 'broken_meta',
            ),
          ],
        ),
      },
      telegram,
    );
    telegram.failMetadata = true;

    final reconciler = StorageReconciler(
      metadata,
      telegram,
      HiveService.instance,
    );
    final report = await reconciler.reconcileAndCleanRemoteStorage();

    expect(report.orphanedFilesCleaned, equals(0));
    expect(report.chunksDeleted, equals(0));
    expect(report.partitionsCleaned, equals(0));
    expect(telegram.deletedMessageIds, isEmpty);
    expect(metadata.updatedPartitions, isEmpty);
    expect(meta.totalFiles, equals(1));
    expect(meta.categories['others']!.count, equals(1));
  });
}
