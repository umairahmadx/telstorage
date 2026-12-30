/*
 * File: download_queue_concurrency_test.dart
 * Description: Regression tests for download queue scheduling under global concurrency pressure.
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
  final Map<String, Completer<void>> gates = {};
  final List<String> started = [];

  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async {
    started.add(record.fileId);
    onProgress(0.1, 'Downloading');
    await gates.putIfAbsent(record.fileId, Completer<void>.new).future;
    onProgress(1.0, 'Done');
    return SaveResult(
      success: true,
      savedPath: '/tmp/${record.name}',
      message: 'OK',
    );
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
    tempDir = await Directory.systemTemp.createTemp('download_queue_conc_');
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
    for (final gate in downloadService.gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await downloadsBox.clear();
    await downloadsBox.close();
    await filesBox.clear();
    await filesBox.close();
    await Hive.box<FolderRecord>(AppConstants.foldersBox).close();
    ServiceLocator.instance.setInitializedForTesting(false);
    TransferConcurrencyCoordinator.instance.reset();
  });

  tearDownAll(() async {
    Connectivity.mockConnectionStatus = null;
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('cancelled job waiting for a coordinator permit never starts', () async {
    TransferConcurrencyCoordinator.instance.setMaxConcurrentForTesting(1);
    TransferConcurrencyCoordinator.instance.acquire();
    final record = _record('cancelled_waiting');
    await HiveService.instance.saveFile(record);

    await queueService.enqueueDownload(
      record,
      policy: DownloadConflictPolicy.overwrite,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await queueService.cancelDownload(record.fileId);
    TransferConcurrencyCoordinator.instance.release();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(downloadService.started, isNot(contains(record.fileId)));
    expect(downloadsBox.get(record.fileId)!.status, 'cancelled');
  });

  test('coordinator reset frees waiting slot for the next queued job',
      () async {
    final coordinator = TransferConcurrencyCoordinator.instance;
    coordinator.setMaxConcurrentForTesting(1);
    coordinator.acquire();
    final first = _record('reset_waiting_first');
    await HiveService.instance.saveFile(first);
    await queueService.enqueueDownload(
      first,
      policy: DownloadConflictPolicy.overwrite,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(downloadService.started, isEmpty);

    coordinator.reset();
    coordinator.setMaxConcurrentForTesting(1);
    final second = _record('after_reset_second');
    await HiveService.instance.saveFile(second);
    await queueService.enqueueDownload(
      second,
      policy: DownloadConflictPolicy.overwrite,
    );
    for (var i = 0;
        i < 50 && !downloadService.started.contains(second.fileId);
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(downloadService.started, contains(second.fileId));
    final firstJob = downloadsBox.get(first.fileId)!;
    expect(firstJob.status, 'failed');
    expect(
        firstJob.error, contains('TransferConcurrencyCoordinator was reset'));
    final firstTask = TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == first.fileId);
    expect(firstTask.status, TransferStatus.failed);
  });

  test('cancelling during connection check keeps job cancelled', () async {
    final checkStarted = Completer<void>();
    final connectionGate = Completer<bool>();
    final record = _record('offline_cancel');
    await HiveService.instance.saveFile(record);
    final queue = DownloadQueueService(
      downloadService,
      AppConstants.downloadsBox,
      connectionCheck: () {
        checkStarted.complete();
        return connectionGate.future;
      },
    );

    await queue.enqueueDownload(record);
    await checkStarted.future;
    await queue.cancelDownload(record.fileId);
    connectionGate.complete(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final job = downloadsBox.get(record.fileId)!;
    expect(job.status, 'cancelled');
    expect(job.error, isNull);
    expect(downloadService.started, isNot(contains(record.fileId)));
  });

  test('queued fourth download starts after a slot frees instead of starving',
      () async {
    final ids = ['q1', 'q2', 'q3', 'q4'];
    for (final id in ids) {
      await HiveService.instance.saveFile(_record(id));
    }

    for (final id in ids) {
      await queueService.enqueueDownload(
        _record(id),
        policy: DownloadConflictPolicy.overwrite,
      );
    }

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(downloadService.started, containsAll(['q1', 'q2', 'q3']));
    expect(downloadService.started, isNot(contains('q4')));

    downloadService.gates['q1']!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(downloadService.started, contains('q4'));

    for (final gate in downloadService.gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      queueService.completedJobs.map((j) => j.fileId),
      containsAll(ids),
    );
  });
}
