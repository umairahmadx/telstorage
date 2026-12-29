/*
 * File: download_queue_remove_active_test.dart
 * Description: Regression test ensuring deleting an active download does not resurrect its queue record.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_concurrency_coordinator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _GatedCancelledDownloadService extends Fake implements DownloadService {
  final Completer<void> gate = Completer<void>();
  bool started = false;

  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async {
    started = true;
    await gate.future;
    throw Exception('Download cancelled by user');
  }
}

FileRecord _record(String id) => FileRecord(
      fileId: id,
      name: '$id.bin',
      metadataMessageId: 1,
      sizeMb: 0.1,
      mimeType: 'application/octet-stream',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'hash_$id',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<DownloadJob> downloadsBox;
  late Box<FileRecord> filesBox;
  late _GatedCancelledDownloadService downloadService;
  late DownloadQueueService queueService;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('download_remove_active_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(DownloadJobAdapter());
    }
    Connectivity.mockConnectionStatus = true;
  });

  setUp(() async {
    TransferConcurrencyCoordinator.instance.reset();
    TransferQueueService.instance.clearAll();
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    downloadsBox = await Hive.openBox<DownloadJob>(AppConstants.downloadsBox);
    await downloadsBox.clear();
    downloadService = _GatedCancelledDownloadService();
    queueService = DownloadQueueService(
      downloadService,
      AppConstants.downloadsBox,
    );
    NotificationService.setMockInitialized(false);
    ServiceLocator.instance.setDownloadQueueForTesting(queueService);
    ServiceLocator.instance.setHiveForTesting(HiveService.instance);
    ServiceLocator.instance.setInitializedForTesting(true);
  });

  tearDown(() async {
    if (!downloadService.gate.isCompleted) downloadService.gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await downloadsBox.clear();
    await downloadsBox.close();
    await filesBox.clear();
    await filesBox.close();
    await Hive.box<FolderRecord>(AppConstants.foldersBox).close();
    ServiceLocator.instance.setInitializedForTesting(false);
    TelegramRateLimiter.instance.reset();
    TransferConcurrencyCoordinator.instance.reset();
  });

  tearDownAll(() async {
    Connectivity.mockConnectionStatus = null;
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('removing an active download does not resurrect its job record',
      () async {
    final record = _record('remove_active');
    await HiveService.instance.saveFile(record);
    await queueService.enqueueDownload(record);
    for (var i = 0; i < 80 && !downloadService.started; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(downloadService.started, isTrue);

    await queueService.deleteJobAndLocalFile(record.fileId);
    expect(downloadsBox.get(record.fileId), isNull);

    downloadService.gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(
      downloadsBox.get(record.fileId),
      isNull,
      reason: 'A cancelled in-flight download must not recreate a deleted job',
    );
  });
}
