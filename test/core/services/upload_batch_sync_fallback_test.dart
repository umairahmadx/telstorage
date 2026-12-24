/*
 * File: upload_batch_sync_fallback_test.dart
 * Description: Regression tests ensuring failed batch metadata updates queue pending add-file sync actions instead of being lost.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/upload_service.dart';

class _BatchMetadataService extends MetadataService {
  final bool shouldFail;
  final List<List<Map<String, dynamic>>> committed = [];

  _BatchMetadataService({required this.shouldFail}) : super(TelegramService());

  @override
  Future<void> addBatchFiles(List<Map<String, dynamic>> filesDataList) async {
    if (shouldFail) {
      throw Exception('batch metadata network failure');
    }
    committed.add(filesDataList);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<PendingAction> pendingBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('upload_batch_sync_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(PendingActionAdapter());
    }
    pendingBox =
        await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
    await pendingBox.clear();
  });

  tearDown(() async {
    await pendingBox.close();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('failed batch metadata update queues pending add-file actions',
      () async {
    final metadata = _BatchMetadataService(shouldFail: true);
    final service = UploadService(
      TelegramService(),
      metadata,
      HiveService.instance,
    );
    final files = [
      {'file_id': 'file-1', 'name': 'one.bin', 'metadata_file_id': 'm1'},
      {'file_id': 'file-2', 'name': 'two.bin', 'metadata_file_id': 'm2'},
    ];

    await service.commitUploadBatch(files);

    expect(pendingBox.length, equals(2));
    final actions = pendingBox.values.toList();
    expect(
      actions.map((a) => a.actionType).toSet(),
      equals({AppConstants.actionAddFileMeta}),
    );
    expect(
      actions.map((a) => (a.payload['fileMeta'] as Map)['file_id']).toSet(),
      equals({'file-1', 'file-2'}),
    );
  });

  test('successful batch metadata update commits without pending actions',
      () async {
    final metadata = _BatchMetadataService(shouldFail: false);
    final service = UploadService(
      TelegramService(),
      metadata,
      HiveService.instance,
    );
    final files = [
      {'file_id': 'file-3', 'name': 'three.bin', 'metadata_file_id': 'm3'},
    ];

    await service.commitUploadBatch(files);

    expect(metadata.committed, equals([files]));
    expect(pendingBox.isEmpty, isTrue);
  });
}
