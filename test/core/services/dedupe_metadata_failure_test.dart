/*
 * File: dedupe_metadata_failure_test.dart
 * Description: Regression test ensuring dedupe-linked uploads enqueue a pending metadata sync when the immediate metadata update fails.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/upload_dedupe.dart';

class _FailingMetadataService extends MetadataService {
  _FailingMetadataService() : super(TelegramService());

  @override
  Future<AppMetadata> fetch() async {
    throw Exception('metadata network unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;
  late Box<PendingAction> pendingBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dedupe_meta_failure_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(PendingActionAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    pendingBox =
        await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
    await filesBox.clear();
    await pendingBox.clear();
  });

  tearDown(() async {
    await filesBox.close();
    await pendingBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('does not dedupe against a record with an empty metadata file id',
      () async {
    await HiveService.instance.saveFile(FileRecord(
      fileId: 'broken_original',
      name: 'broken.bin',
      metadataMessageId: 12,
      metadataFileId: '   ',
      sizeMb: 1.0,
      mimeType: 'application/octet-stream',
      uploadedAt: DateTime(2026),
      chunkCount: 1,
      sha256Hash: 'same_hash',
    ));

    final result = await UploadDeduplicator(
      HiveService.instance,
      _FailingMetadataService(),
    ).tryLink(
      fileId: 'linked',
      name: 'linked.bin',
      folderId: null,
      hash: 'same_hash',
      sizeMb: 1.0,
      mimeType: 'application/octet-stream',
      skipGlobalMetadataUpdate: false,
      onProgress: (progress, status) {},
    );

    expect(result, isNull);
    expect(HiveService.instance.getFile('linked'), isNull);
  });

  test('failed metadata update queues a pending add-file sync action',
      () async {
    await HiveService.instance.saveFile(FileRecord(
      fileId: 'original',
      name: 'original.bin',
      metadataMessageId: 12,
      metadataFileId: 'shared_meta',
      sizeMb: 1.0,
      mimeType: 'application/octet-stream',
      uploadedAt: DateTime(2026),
      chunkCount: 1,
      sha256Hash: 'same_hash',
    ));

    final result = await UploadDeduplicator(
      HiveService.instance,
      _FailingMetadataService(),
    ).tryLink(
      fileId: 'linked',
      name: 'linked.bin',
      folderId: null,
      hash: 'same_hash',
      sizeMb: 1.0,
      mimeType: 'application/octet-stream',
      skipGlobalMetadataUpdate: false,
      onProgress: (progress, status) {},
    );

    expect(result, isNotNull);
    expect(result!.savedFile.metadataFileId, equals('shared_meta'));
    expect(pendingBox.length, equals(1));
    final action = pendingBox.values.single;
    expect(action.actionType, equals(AppConstants.actionAddFileMeta));
    final fileMeta = action.payload['fileMeta'] as Map;
    expect(fileMeta['file_id'], equals('linked'));
    expect(fileMeta['metadata_file_id'], equals('shared_meta'));
    expect(HiveService.instance.getFile('linked'), isNotNull);
  });
}
