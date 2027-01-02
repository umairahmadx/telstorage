/*
 * File: download_resume_status_test.dart
 * Description: Regression test ensuring resuming an active paused download restores the downloading task status.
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
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_concurrency_coordinator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _GatedDownloadService extends Fake implements DownloadService {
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
    onProgress(0.1, 'Downloading');
    await gate.future;
    return const SaveResult(success: true, message: 'ok');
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
  late _GatedDownloadService downloadService;
  late DownloadQueueService queueService;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('download_resume_status_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(FileRecordAdapter());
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
    downloadService = _GatedDownloadService();
    queueService = DownloadQueueService(
      downloadService,
      AppConstants.downloadsBox,
    );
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

  test('resuming an active paused download restores downloading status',
      () async {
    final record = _record('resume_status');
    await HiveService.instance.saveFile(record);
    await queueService.enqueueDownload(record);
    for (var i = 0; i < 80 && !downloadService.started; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(downloadService.started, isTrue);

    await queueService.pauseDownload(record.fileId);
    TransferTask task() => TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == record.fileId);
    expect(task().status, equals(TransferStatus.paused));

    TransferQueueService.instance.resumeTask(record.fileId);
    for (var i = 0; i < 50; i++) {
      if (task().status == TransferStatus.downloading &&
          task().currentStage == 'Resuming download…') {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(task().status, equals(TransferStatus.downloading));
    expect(task().currentStage, equals('Resuming download…'));

    downloadService.gate.complete();
    for (var i = 0; i < 80; i++) {
      if (downloadsBox.get(record.fileId)?.status == 'completed') break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(downloadsBox.get(record.fileId)?.status, equals('completed'));
  });
}
