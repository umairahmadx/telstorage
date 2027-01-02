/*
 * File: sync_partition_fetch_retry_test.dart
 * Description: Regression test ensuring a failed partition fetch does not cache its ETag and block later retries.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_partition.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/sync_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _FlakyPartitionMetadata extends MetadataService {
  final AppMetadata meta;
  FolderPartition? partition;
  int fetchPartitionCalls = 0;

  _FlakyPartitionMetadata(this.meta) : super(TelegramService());

  @override
  Future<AppMetadata> fetch() async => meta;

  @override
  Future<FolderPartition?> fetchFolderPartition(String folderId) async {
    fetchPartitionCalls++;
    return partition;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late Box<int> partitionSyncBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('partition_fetch_retry_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    partitionSyncBox = await Hive.openBox<int>(AppConstants.partitionSyncBox);
    await filesBox.clear();
    await partitionSyncBox.clear();
    Connectivity.mockConnectionStatus = true;
  });

  tearDown(() async {
    Connectivity.mockConnectionStatus = null;
    await filesBox.close();
    await partitionSyncBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('failed partition fetch retries on subsequent sync', () async {
    final meta = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 1,
      totalFiles: 1,
      metadataMessageId: 100,
      folders: <Folder>[],
      folderPartitionsMap: {AppConstants.rootFolderPartitionId: 200},
      recentFiles: <FileRef>[],
      categories: <String, CategoryStat>{},
      lastSynced: DateTime(2026),
    );
    final metadata = _FlakyPartitionMetadata(meta);
    final syncService = SyncService(metadata, HiveService.instance);

    final first = await syncService.syncFolderPartition(
      AppConstants.rootFolderPartitionId,
      meta: meta,
    );

    expect(first, isFalse);
    expect(metadata.fetchPartitionCalls, equals(1));
    expect(
      HiveService.instance
          .getFolderPartitionMessageId(AppConstants.rootFolderPartitionId),
      isNull,
      reason: 'failed fetch must not cache the cloud ETag',
    );

    metadata.partition = FolderPartition(
      folderId: AppConstants.rootFolderPartitionId,
      messageId: 200,
      files: [
        FileRef(
          fileId: 'remote_file',
          metaFileId: 'remote_meta',
          name: 'remote.txt',
          sizeMb: 1,
        ),
      ],
    );
    final second = await syncService.syncFolderPartition(
      AppConstants.rootFolderPartitionId,
      meta: meta,
    );

    expect(second, isTrue);
    expect(metadata.fetchPartitionCalls, equals(2));
    expect(
      HiveService.instance
          .getFolderPartitionMessageId(AppConstants.rootFolderPartitionId),
      equals(200),
    );
    expect(HiveService.instance.getFile('remote_file'), isNotNull);
  });
}
