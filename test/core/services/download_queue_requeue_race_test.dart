/*
 * File: download_queue_requeue_race_test.dart
 * Description: Regression test ensuring a cancelled in-flight download finishes before a re-enqueued run of the same file starts.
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
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_concurrency_coordinator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _SequencedDownloadService extends Fake implements DownloadService {
  final Map<String, List<Completer<void>>> gates = {};
  final List<String> started = [];
  final List<DownloadConflictPolicy> policies = [];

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
    policies.add(policy);
    final gate = Completer<void>();
    gates.putIfAbsent(record.fileId, () => []).add(gate);
    onProgress(0.1, 'Downloading');
    await gate.future;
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

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 60; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Condition was not met');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<DownloadJob> downloadsBox;
  late Box<FileRecord> filesBox;
  late _SequencedDownloadService downloadService;
  late DownloadQueueService queueService;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('download_requeue_race_');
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
    downloadService = _SequencedDownloadService();
    queueService = DownloadQueueService(
      downloadService,
      AppConstants.downloadsBox,
    );
    ServiceLocator.instance.setDownloadQueueForTesting(queueService);
    ServiceLocator.instance.setHiveForTesting(HiveService.instance);
    ServiceLocator.instance.setInitializedForTesting(true);
  });

  tearDown(() async {
    for (final gates in downloadService.gates.values) {
      for (final gate in gates) {
        if (!gate.isCompleted) gate.complete();
      }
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

  test('re-enqueued job waits for cancelled in-flight run before restarting',
      () async {
    final record = _record('requeue_race');
    await HiveService.instance.saveFile(record);

    await queueService.enqueueDownload(
      record,
      policy: DownloadConflictPolicy.overwrite,
    );
    await _waitUntil(() => downloadService.started.length == 1);

    await queueService.cancelDownload(record.fileId);
    await queueService.enqueueDownload(
      record,
      policy: DownloadConflictPolicy.skip,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      downloadService.started.length,
      equals(1),
      reason: 'new run must wait for the cancelled in-flight run to unwind',
    );
    expect(downloadsBox.get(record.fileId)!.status, equals('queued'));

    downloadService.gates[record.fileId]![0].complete();
    await _waitUntil(() => downloadService.started.length == 2);

    downloadService.gates[record.fileId]![1].complete();
    await _waitUntil(
      () => downloadsBox.get(record.fileId)?.status == 'completed',
    );

    expect(downloadService.started.length, equals(2));
    expect(downloadService.policies, [
      DownloadConflictPolicy.overwrite,
      DownloadConflictPolicy.skip,
    ]);
    expect(downloadsBox.get(record.fileId)!.progress, equals(1.0));
  });
}
