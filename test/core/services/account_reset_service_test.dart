/*
 * File: account_reset_service_test.dart
 * Description: Unit tests validating the AccountResetService channel wipe, unpinning, and pristine state re-initialization.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_partition.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/account_reset_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _FakeTelegramResetService extends TelegramService {
  final List<int> deletedMessageIds = [];
  final Map<String, Uint8List> files = {};
  bool unpinnedAll = false;
  int pinnedMsgId = 0;
  int uploadCount = 0;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    final bytes = files[fileId];
    if (bytes == null) throw StateError('Missing file $fileId');
    return bytes;
  }

  @override
  Future<void> deleteMessage(int messageId) async {
    deletedMessageIds.add(messageId);
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds.where((id) => id > 0));
  }

  @override
  Future<void> unpinAllMessages() async {
    unpinnedAll = true;
  }

  @override
  Future<void> pinMessage(int messageId) async {
    pinnedMsgId = messageId;
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String fileName, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCount++;
    return {
      'message_id': 900 + uploadCount,
      'file_id': 'file-$uploadCount',
    };
  }
}

class _FakeMetadataResetService extends MetadataService {
  AppMetadata meta;
  final Map<String, FolderPartition> partitions;
  bool throwOnFetch = false;

  _FakeMetadataResetService(
    this.meta,
    TelegramService telegram, {
    this.partitions = const {},
  }) : super(telegram);

  @override
  Future<AppMetadata> fetch() async {
    if (throwOnFetch) throw StateError('network unavailable');
    return meta;
  }

  @override
  Future<FolderPartition?> fetchFolderPartition(String folderId) async =>
      partitions[folderId];
}

class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> _storage = {};

  @override
  Future<String?> read(
          {required String key,
          AppleOptions? iOptions,
          AndroidOptions? aOptions,
          LinuxOptions? lOptions,
          WebOptions? webOptions,
          AppleOptions? mOptions,
          WindowsOptions? wOptions}) async =>
      _storage[key];

  @override
  Future<void> write(
      {required String key,
      required String? value,
      AppleOptions? iOptions,
      AndroidOptions? aOptions,
      LinuxOptions? lOptions,
      WebOptions? webOptions,
      AppleOptions? mOptions,
      WindowsOptions? wOptions}) async {
    if (value != null) _storage[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('reset_test_');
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
    await Hive.openBox<int>(AppConstants.partitionSyncBox);
    await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
  });

  tearDown(() async {
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test(
      'AccountResetService deletes messages, unpins, clears hive, and creates fresh metadata',
      () async {
    final fakeTelegram = _FakeTelegramResetService();
    final fakeStorage = _FakeSecureStorage();
    await fakeStorage.write(
        key: AppConstants.keyEmail, value: 'test@example.com');

    final meta = AppMetadata(
      owner: 'test@example.com',
      storageUsedMb: 100.0,
      totalFiles: 5,
      metadataMessageId: 10,
      folders: [
        Folder(
            id: 'f1',
            name: 'Old Folder',
            createdAt: DateTime.now(),
            itemCount: 2)
      ],
      folderPartitionsMap: {'root': 20, 'f1': 30},
      recentFiles: [
        FileRef(
          fileId: 'file-1',
          metaFileId: 'mf-1',
          name: 'file1.txt',
          metadataMessageId: 40,
        ),
      ],
      categories: {},
      lastSynced: DateTime.now(),
    );

    final fakeMetadata = _FakeMetadataResetService(
      meta,
      fakeTelegram,
      partitions: {
        'root':
            FolderPartition(folderId: 'root', messageId: 20, files: const []),
        'f1': FolderPartition(folderId: 'f1', messageId: 30, files: const []),
      },
    );
    final hive = HiveService.instance;

    // Seed some local data
    await hive.saveFolder(FolderRecord(
      id: 'f1',
      name: 'Old Folder',
      createdAt: DateTime.now(),
      itemCount: 2,
    ));
    await hive.saveFile(FileRecord(
      fileId: 'file-1',
      name: 'file1.txt',
      folderId: 'f1',
      metadataMessageId: 40,
      sizeMb: 50.0,
      mimeType: 'text/plain',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: '',
    ));

    expect(hive.totalFolders, 1);
    expect(hive.totalFiles, 1);

    final service = AccountResetService(
      telegram: fakeTelegram,
      metadata: fakeMetadata,
      hive: hive,
      storage: fakeStorage,
    );

    final result = await service.resetChannelAndLocalData();

    expect(result.isSuccess, isTrue);
    expect(fakeTelegram.unpinnedAll, isTrue);
    expect(fakeTelegram.deletedMessageIds, containsAll([10, 20, 30, 40]));
    expect(hive.totalFolders, 0);
    expect(hive.totalFiles, 0);

    // Verify fresh metadata was uploaded and pinned
    expect(fakeTelegram.pinnedMsgId, greaterThan(0));
    final savedMetaMsgId =
        await fakeStorage.read(key: AppConstants.keyMetadataMessageId);
    expect(savedMetaMsgId, isNotNull);
  });

  test(
      'AccountResetService deletes chunks and thumbnails for all partitioned files',
      () async {
    final fakeTelegram = _FakeTelegramResetService();
    final fakeStorage = _FakeSecureStorage();
    await fakeStorage.write(
        key: AppConstants.keyEmail, value: 'test@example.com');
    Uint8List metadataFor(String fileId, List<int> chunkIds, int thumbId) {
      return Uint8List.fromList(utf8.encode(jsonEncode({
        'file_id': fileId,
        'chunks': [
          for (final id in chunkIds) {'message_id': id},
        ],
        'thumbnail_message_id': thumbId,
      })));
    }

    fakeTelegram.files['mf-1'] = metadataFor('file-1', [60], 61);
    fakeTelegram.files['mf-2'] = metadataFor('file-2', [50, 51], 52);

    final recentRef = FileRef(
      fileId: 'file-1',
      metaFileId: 'mf-1',
      name: 'file1.txt',
      metadataMessageId: 40,
    );
    final olderRef = FileRef(
      fileId: 'file-2',
      metaFileId: 'mf-2',
      name: 'file2.txt',
      metadataMessageId: 41,
    );
    final meta = AppMetadata(
      owner: 'test@example.com',
      storageUsedMb: 100.0,
      totalFiles: 5,
      metadataMessageId: 10,
      folders: [],
      folderPartitionsMap: {'root': 20, 'f1': 30},
      recentFiles: [recentRef],
      categories: {},
      lastSynced: DateTime.now(),
    );
    final fakeMetadata = _FakeMetadataResetService(
      meta,
      fakeTelegram,
      partitions: {
        'root': FolderPartition(
          folderId: 'root',
          messageId: 20,
          files: [recentRef],
        ),
        'f1': FolderPartition(
          folderId: 'f1',
          messageId: 30,
          files: [olderRef],
        ),
      },
    );
    final service = AccountResetService(
      telegram: fakeTelegram,
      metadata: fakeMetadata,
      hive: HiveService.instance,
      storage: fakeStorage,
    );

    final result = await service.resetChannelAndLocalData();

    expect(result.isSuccess, isTrue);
    expect(
      fakeTelegram.deletedMessageIds,
      containsAll([10, 20, 30, 40, 41, 50, 51, 52, 60, 61]),
    );
  });

  test(
      'AccountResetService aborts without deleting anything when a partition cannot be fetched',
      () async {
    final fakeTelegram = _FakeTelegramResetService();
    final fakeStorage = _FakeSecureStorage();
    await fakeStorage.write(
        key: AppConstants.keyEmail, value: 'test@example.com');
    final meta = AppMetadata(
      owner: 'test@example.com',
      storageUsedMb: 50.0,
      totalFiles: 1,
      metadataMessageId: 10,
      folders: [
        Folder(id: 'f1', name: 'Old Folder', createdAt: DateTime.now()),
      ],
      folderPartitionsMap: {'root': 20, 'f1': 30},
      recentFiles: const [],
      categories: {},
      lastSynced: DateTime.now(),
    );
    final fakeMetadata = _FakeMetadataResetService(
      meta,
      fakeTelegram,
      partitions: {
        'root':
            FolderPartition(folderId: 'root', messageId: 20, files: const []),
      },
    );
    final hive = HiveService.instance;
    await hive.saveFolder(FolderRecord(
      id: 'f1',
      name: 'Old Folder',
      createdAt: DateTime.now(),
    ));
    final service = AccountResetService(
      telegram: fakeTelegram,
      metadata: fakeMetadata,
      hive: hive,
      storage: fakeStorage,
    );

    final result = await service.resetChannelAndLocalData();

    expect(result.isSuccess, isFalse);
    expect(fakeTelegram.deletedMessageIds, isEmpty);
    expect(fakeTelegram.unpinnedAll, isFalse);
    expect(fakeTelegram.uploadCount, 0);
    expect(hive.totalFolders, 1);
    expect(meta.folderPartitionsMap.containsKey('f1'), isTrue);
  });

  test(
      'AccountResetService aborts without wiping local state when metadata fetch fails',
      () async {
    final fakeTelegram = _FakeTelegramResetService();
    final fakeStorage = _FakeSecureStorage();
    final meta = AppMetadata(
      owner: 'test@example.com',
      storageUsedMb: 0,
      totalFiles: 0,
      metadataMessageId: 0,
      folders: const [],
      categories: {},
      lastSynced: DateTime.now(),
    );
    final fakeMetadata = _FakeMetadataResetService(meta, fakeTelegram)
      ..throwOnFetch = true;
    final hive = HiveService.instance;
    await hive.saveFolder(FolderRecord(
      id: 'keep_me',
      name: 'Keep Me',
      createdAt: DateTime.now(),
    ));
    final service = AccountResetService(
      telegram: fakeTelegram,
      metadata: fakeMetadata,
      hive: hive,
      storage: fakeStorage,
    );

    final result = await service.resetChannelAndLocalData();

    expect(result.isSuccess, isFalse);
    expect(fakeTelegram.deletedMessageIds, isEmpty);
    expect(fakeTelegram.unpinnedAll, isFalse);
    expect(fakeTelegram.uploadCount, 0);
    expect(hive.totalFolders, 1);
  });
}
