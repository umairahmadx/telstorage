/*
 * File: file_manager_shared_rename_test.dart
 * Description: Regression tests ensuring rename/move keeps shared per-file metadata messages used by another linked copy.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _RenameTelegram extends TelegramService {
  final List<int> deletedMessageIds = [];
  int uploadSequence = 0;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'chunks': [
        {'message_id': 70, 'file_id': 'chunk_file'}
      ],
      'thumbnail_message_id': 71,
    })));
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadSequence++;
    return {
      'message_id': 80 + uploadSequence,
      'file_id': 'uploaded_meta_$uploadSequence',
    };
  }

  @override
  Future<void> deleteMessage(int messageId) async {
    deletedMessageIds.add(messageId);
  }
}

class _RenameMetadata extends MetadataService {
  AppMetadata? lastMeta;
  FileRef? lastRef;

  _RenameMetadata(super.telegram);

  @override
  Future<AppMetadata> fetch() async => AppMetadata(
        owner: 'owner@example.com',
        storageUsedMb: 0,
        totalFiles: 0,
        metadataMessageId: 1,
        folders: <Folder>[],
        folderPartitionsMap: <String, int>{},
        recentFiles: <FileRef>[],
        categories: <String, CategoryStat>{},
        lastSynced: DateTime(2026),
      );

  @override
  Future<void> update(AppMetadata meta) async {
    lastMeta = meta;
  }

  @override
  Future<void> updateFileRef(
    FileRef ref, {
    String? oldFolderId,
    bool folderChanged = false,
  }) async {
    lastRef = ref;
  }
}

FileRecord _record({
  required String id,
  required int metadataMessageId,
  required String metadataFileId,
  required String sha256,
  String? folderId,
}) {
  return FileRecord(
    fileId: id,
    name: '$id.bin',
    folderId: folderId,
    metadataMessageId: metadataMessageId,
    metadataFileId: metadataFileId,
    sizeMb: 1,
    mimeType: 'application/octet-stream',
    uploadedAt: DateTime(2026),
    chunkCount: 1,
    sha256Hash: sha256,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late Box<FolderRecord> foldersBox;
  late _RenameTelegram telegram;
  late FileManagerService fileManager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('file_rename_shared_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    foldersBox = await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    telegram = _RenameTelegram();
    fileManager = FileManagerService(
      _RenameMetadata(telegram),
      telegram,
      HiveService.instance,
    );
  });

  tearDown(() async {
    await filesBox.close();
    await foldersBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('renaming a dedupe-linked copy keeps the shared metadata message',
      () async {
    await HiveService.instance.saveFile(_record(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    ));
    await HiveService.instance.saveFile(_record(
      id: 'linked',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    ));

    await fileManager.renameFile('linked', 'renamed.bin');

    expect(telegram.deletedMessageIds, isEmpty);
    final original = HiveService.instance.getFile('original')!;
    expect(original.metadataMessageId, equals(50));
    expect(original.metadataFileId, equals('shared_meta'));
    final linked = HiveService.instance.getFile('linked')!;
    expect(linked.name, equals('renamed.bin'));
    expect(linked.metadataMessageId, equals(81));
    expect(linked.metadataFileId, equals('uploaded_meta_1'));
  });

  test('moving a dedupe-linked copy keeps the shared metadata message',
      () async {
    await HiveService.instance.saveFile(_record(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    ));
    await HiveService.instance.saveFile(_record(
      id: 'linked',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    ));

    await fileManager.moveFile('linked', 'folder_b', oldFolderId: 'folder_a');

    expect(telegram.deletedMessageIds, isEmpty);
    final linked = HiveService.instance.getFile('linked')!;
    expect(linked.folderId, equals('folder_b'));
    expect(linked.metadataMessageId, equals(81));
  });

  test('renaming a copy with unique metadata deletes only its old message',
      () async {
    await HiveService.instance.saveFile(_record(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'original_meta',
      sha256: 'same_hash',
    ));
    await HiveService.instance.saveFile(_record(
      id: 'copy',
      metadataMessageId: 60,
      metadataFileId: 'copy_meta',
      sha256: 'same_hash',
    ));

    await fileManager.renameFile('copy', 'renamed_copy.bin');

    expect(telegram.deletedMessageIds, equals([60]));
    expect(HiveService.instance.getFile('copy')!.metadataMessageId, equals(81));
  });
}
