/*
 * File: file_manager_copy_after_delete_test.dart
 * Description: Regression test ensuring queued copies still sync after the source file was deleted locally.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _CopyTelegram extends TelegramService {
  final List<String> downloadedFileIds = [];
  final Map<String, Uint8List> uploadedFiles = {};

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    downloadedFileIds.add(fileId);
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'file_id': 'original_file_id',
      'name': 'test.txt',
      'folder_id': 'source_folder',
      'sha256': 'same_hash',
      'size_mb': 1.0,
      'mime_type': 'text/plain',
      'chunk_count': 1,
      'chunks': [],
      'uploaded_at': '2026-01-01T00:00:00.000Z',
    })));
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadedFiles[filename] = bytes;
    return {'message_id': 999, 'file_id': 'copied_meta_file_id'};
  }
}

class _CopyMetadataService extends MetadataService {
  final List<FileRef> addedRefs = [];

  _CopyMetadataService(super.telegram);

  @override
  Future<AppMetadata> fetch() async => AppMetadata(
        owner: 'owner@example.com',
        storageUsedMb: 0,
        totalFiles: 0,
        metadataMessageId: 1,
        folders: const [],
        categories: const {},
        lastSynced: DateTime(2026),
      );

  @override
  Future<void> addFileRef(
    FileRef ref,
    double sizeMb,
    String mimeType,
  ) async {
    addedRefs.add(ref);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late _CopyTelegram telegram;
  late _CopyMetadataService metadata;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('copy_after_delete_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await filesBox.clear();
    telegram = _CopyTelegram();
    metadata = _CopyMetadataService(telegram);
  });

  tearDown(() async {
    await filesBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('queued copy syncs using optimistic copy metadata after source deletion',
      () async {
    await HiveService.instance.saveFile(FileRecord(
      fileId: 'copied_file_id',
      name: 'test_copy.txt',
      folderId: 'target_folder',
      metadataMessageId: 200,
      metadataFileId: 'original_meta_file_id',
      thumbnailFileId: 'thumb_id',
      sizeMb: 1.0,
      mimeType: 'text/plain',
      uploadedAt: DateTime(2026),
      chunkCount: 1,
      sha256Hash: 'same_hash',
    ));

    final fileManager = FileManagerService(
      metadata,
      telegram,
      HiveService.instance,
    );
    await fileManager.copyFile(
      originalFileId: 'original_file_id',
      newFileId: 'copied_file_id',
      newName: 'renamed_copy.txt',
      targetFolderId: 'target_folder',
    );

    expect(telegram.downloadedFileIds, equals(['original_meta_file_id']));
    final uploaded = telegram.uploadedFiles['copied_file_id.json'];
    expect(uploaded, isNotNull);
    final decoded = jsonDecode(utf8.decode(uploaded!)) as Map<String, dynamic>;
    expect(decoded['file_id'], equals('copied_file_id'));
    expect(decoded['name'], equals('renamed_copy.txt'));
    expect(decoded['folder_id'], equals('target_folder'));

    final saved = HiveService.instance.getFile('copied_file_id');
    expect(saved, isNotNull);
    expect(saved!.metadataMessageId, equals(999));
    expect(saved.metadataFileId, equals('copied_meta_file_id'));
    expect(saved.name, equals('renamed_copy.txt'));
    expect(metadata.addedRefs.single.fileId, equals('copied_file_id'));
  });
}
