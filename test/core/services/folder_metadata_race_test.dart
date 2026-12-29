/*
 * File: folder_metadata_race_test.dart
 * Description: Regression test ensuring concurrent folder mutations do not lose updates in remote metadata.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _RacingTelegram extends TelegramService {
  final Completer<void> uploadGate = Completer<void>();
  Uint8List? stored;
  int _nextMessageId = 10;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async =>
      stored!;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    await uploadGate.future;
    stored = bytes;
    return {'message_id': ++_nextMessageId, 'file_id': 'meta_$_nextMessageId'};
  }

  @override
  Future<void> pinMessage(int messageId) async {}

  @override
  Future<void> deleteMessage(int messageId) async {}
}

class _MemoryStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(
          {required String key,
          dynamic iOptions,
          AndroidOptions? aOptions,
          LinuxOptions? lOptions,
          WebOptions? webOptions,
          dynamic mOptions,
          WindowsOptions? wOptions}) async =>
      values[key];

  @override
  Future<void> write(
      {required String key,
      required String? value,
      dynamic iOptions,
      AndroidOptions? aOptions,
      LinuxOptions? lOptions,
      WebOptions? webOptions,
      dynamic mOptions,
      WindowsOptions? wOptions}) async {
    if (value != null) values[key] = value;
  }
}

class _RecordingHive extends Fake implements HiveService {
  final List<FolderRecord> savedFolders = [];

  @override
  Future<void> saveFolder(FolderRecord record) async {
    savedFolders.add(record);
  }

  @override
  Future<void> renameFolder(String folderId, String newName) async {}

  @override
  Future<void> moveFolder(String folderId, String? parentId) async {}

  @override
  Future<void> removeFolderPartitionMessageId(String folderId) async {}

  @override
  Future<void> deleteFolder(String folderId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('concurrent createFolder calls preserve both folders in metadata',
      () async {
    final telegram = _RacingTelegram();
    final storage = _MemoryStorage();
    final hive = _RecordingHive();
    final initial = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 0,
      totalFiles: 0,
      metadataMessageId: 0,
      folders: [],
      categories: {},
      lastSynced: DateTime(2026),
    );
    telegram.stored =
        Uint8List.fromList(utf8.encode(jsonEncode(initial.toJson())));
    storage.values[AppConstants.keyMetadataFileId] = 'meta_initial';
    storage.values[AppConstants.keyMetadataMessageId] = '1';

    final metadata = MetadataService(telegram, storage: storage);
    final manager = FileManagerService(metadata, telegram, hive);

    final first = manager.createFolder('Alpha', folderId: 'folder_a');
    final second = manager.createFolder('Beta', folderId: 'folder_b');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    telegram.uploadGate.complete();
    await Future.wait([first, second]);

    final latest = await metadata.fetch();
    expect(
      latest.folders.map((folder) => folder.id).toSet(),
      equals({'folder_a', 'folder_b'}),
      reason: 'concurrent folder creates must not drop each other',
    );
    expect(hive.savedFolders, hasLength(2));
  });

  test('deleting one folder while creating another preserves both changes',
      () async {
    final telegram = _RacingTelegram();
    final storage = _MemoryStorage();
    final hive = _RecordingHive();
    final initial = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 0,
      totalFiles: 0,
      metadataMessageId: 0,
      folders: [
        Folder(
          id: 'folder_a',
          name: 'Alpha',
          createdAt: DateTime(2026),
        ),
      ],
      categories: {},
      lastSynced: DateTime(2026),
    );
    telegram.stored =
        Uint8List.fromList(utf8.encode(jsonEncode(initial.toJson())));
    storage.values[AppConstants.keyMetadataFileId] = 'meta_initial';
    storage.values[AppConstants.keyMetadataMessageId] = '1';

    final metadata = MetadataService(telegram, storage: storage);
    final manager = FileManagerService(metadata, telegram, hive);

    final create = manager.createFolder('Beta', folderId: 'folder_b');
    final delete =
        manager.deleteFolder('folder_a', folderIds: const ['folder_a']);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    telegram.uploadGate.complete();
    await Future.wait([create, delete]);

    final latest = await metadata.fetch();
    expect(
      latest.folders.map((folder) => folder.id).toSet(),
      equals({'folder_b'}),
      reason: 'folder deletion and creation must not overwrite each other',
    );
  });
}
