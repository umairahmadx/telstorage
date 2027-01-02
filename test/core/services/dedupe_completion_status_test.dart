/*
 * File: dedupe_completion_status_test.dart
 * Description: Regression test ensuring dedupe-linked uploads finish with a completed transfer status.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<FileRecord> filesBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dedupe_status_test_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await filesBox.clear();
    Connectivity.mockConnectionStatus = true;
    ServiceLocator.instance.setInitializedForTesting(false);
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    Connectivity.mockConnectionStatus = null;
    await filesBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('dedupe-linked upload stays completed after progress reporting',
      () async {
    await HiveService.instance.saveFile(FileRecord(
      fileId: 'original_dedupe_file',
      name: 'original.jpg',
      metadataMessageId: 12,
      metadataFileId: 'shared_meta',
      sizeMb: 0.0001,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'dedupe_hash',
    ));

    const taskId = 'dedupe_status_task';
    final service = UploadService(
      TelegramService(),
      MetadataService(TelegramService()),
      HiveService.instance,
    );

    final result = await service.uploadFile(
      Uint8List.fromList(List.filled(64, 7)),
      'copy.jpg',
      null,
      (_, __) {},
      taskId: taskId,
      precomputedHash: 'dedupe_hash',
      skipGlobalMetadataUpdate: true,
      suppressCompletionNotification: true,
    );

    expect(result.isSuccess, isTrue);
    final task =
        TransferQueueService.instance.tasks.firstWhere((t) => t.id == taskId);
    expect(task.status, TransferStatus.completed);
    expect(task.progress, 1.0);
  });
}
