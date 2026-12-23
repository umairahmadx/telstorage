/*
 * File: deduped_file_deletion_test.dart
 * Description: Regression tests ensuring deleting one linked or copied file keeps shared Telegram payload messages for remaining copies.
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

class _DeletionTelegram extends TelegramService {
  final List<int> deletedMessageIds = [];
  String metadataJson = '{"chunks": []}';

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    return Uint8List.fromList(utf8.encode(metadataJson));
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds);
  }

  @override
  Future<void> deleteMessage(int messageId) async {
    deletedMessageIds.add(messageId);
  }
}

class _DeletionMetadata extends MetadataService {
  _DeletionMetadata(super.telegram);

  @override
  Future<AppMetadata> fetch() async => AppMetadata(
        owner: 'owner@example.com',
        storageUsedMb: 0,
        totalFiles: 0,
        metadataMessageId: 1,
        folders: const [],
        categories: const {},
        lastSynced: DateTime.now(),
      );

  @override
  Future<void> removeFile(
    AppMetadata meta,
    String fileId,
    double sizeMb,
    String mimeType, {
    String? folderId,
  }) async {}
}

FileRecord _record({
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
    sizeMb: 2,
    mimeType: 'application/octet-stream',
    uploadedAt: DateTime(2026),
    chunkCount: 1,
    sha256Hash: sha256,
    thumbnailFileId: 'thumb_file',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late Box<FolderRecord> foldersBox;
  late _DeletionTelegram telegram;
  late FileManagerService fileManager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('file_delete_shared_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    foldersBox = await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    await filesBox.clear();
    telegram = _DeletionTelegram();
    fileManager = FileManagerService(
      _DeletionMetadata(telegram),
      telegram,
      HiveService.instance,
    );
  });

  tearDown(() async {
    await filesBox.close();
    await foldersBox.close();
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('deleting a dedupe-linked copy preserves shared remote messages',
      () async {
    final original = _record(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    );
    final linked = _record(
      id: 'linked',
      metadataMessageId: 50,
      metadataFileId: 'shared_meta',
      sha256: 'same_hash',
    );
    await HiveService.instance.saveFile(original);
    await HiveService.instance.saveFile(linked);

    telegram.metadataJson = jsonEncode({
      'chunks': [
        {'message_id': 70}
      ],
      'thumbnail_message_id': 71
    });

    await fileManager.deleteFile('linked');

    expect(telegram.deletedMessageIds, isEmpty);
    expect(HiveService.instance.getFile('linked'), isNull);
    expect(HiveService.instance.getFile('original'), isNotNull);
  });

  test('deleting a copied file removes its metadata but keeps shared chunks',
      () async {
    final original = _record(
      id: 'original',
      metadataMessageId: 50,
      metadataFileId: 'original_meta',
      sha256: 'same_hash',
    );
    final copy = _record(
      id: 'copy',
      metadataMessageId: 60,
      metadataFileId: 'copy_meta',
      sha256: 'same_hash',
    );
    await HiveService.instance.saveFile(original);
    await HiveService.instance.saveFile(copy);

    telegram.metadataJson = jsonEncode({
      'chunks': [
        {'message_id': 70}
      ],
      'thumbnail_message_id': 71
    });

    await fileManager.deleteFile('copy');

    expect(telegram.deletedMessageIds, equals([60]));
    expect(HiveService.instance.getFile('copy'), isNull);
    expect(HiveService.instance.getFile('original'), isNotNull);
  });

  test('deleting the last file removes metadata, chunks, and thumbnail',
      () async {
    await HiveService.instance.saveFile(_record(
      id: 'only',
      metadataMessageId: 80,
      metadataFileId: 'only_meta',
      sha256: 'only_hash',
    ));
    telegram.metadataJson = jsonEncode({
      'chunks': [
        {'message_id': 90}
      ],
      'thumbnail_message_id': 91
    });

    await fileManager.deleteFile('only');

    expect(telegram.deletedMessageIds, containsAll([80, 90, 91]));
  });
}
