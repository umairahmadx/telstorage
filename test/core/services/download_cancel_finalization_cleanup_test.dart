/*
 * File: download_cancel_finalization_cleanup_test.dart
 * Description: Regression test ensuring cancelling a download during final file save removes the newly saved file.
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

class _GatedFinalizingDownloadService extends Fake implements DownloadService {
  final Completer<void> gate = Completer<void>();
  final String savedPath;
  bool started = false;

  _GatedFinalizingDownloadService(this.savedPath);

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
    onProgress(0.9, 'Finalizing download…');
    await gate.future;
    return SaveResult(success: true, message: 'ok', savedPath: savedPath);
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
  late _GatedFinalizingDownloadService downloadService;
  late DownloadQueueService queueService;
  late List<String> deletedPaths;

  setUpAll(() async {
    tempDir =
        await Directory.systemTemp.createTemp('download_cancel_finalize_');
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
    deletedPaths = [];
    downloadService =
        _GatedFinalizingDownloadService('/downloads/cancelled_output.bin');
    queueService = DownloadQueueService(
      downloadService,
      AppConstants.downloadsBox,
      deleteLocalFile: (path) async {
        deletedPaths.add(path);
        return true;
      },
    );
    NotificationService.setMockInitialized(true);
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

  test('cancelling during finalization removes the finalized file', () async {
    final record = _record('cancel_finalize');
    await HiveService.instance.saveFile(record);
    await queueService.enqueueDownload(record);
    for (var i = 0; i < 80 && !downloadService.started; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(downloadService.started, isTrue);

    await queueService.cancelDownload(record.fileId);
    expect(downloadsBox.get(record.fileId)?.status, equals('cancelled'));

    downloadService.gate.complete();
    for (var i = 0; i < 80 && deletedPaths.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(deletedPaths, contains('/downloads/cancelled_output.bin'));
    expect(downloadsBox.get(record.fileId)?.status, equals('cancelled'));
  });
}
