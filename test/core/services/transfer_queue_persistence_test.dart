/*
 * File: transfer_queue_persistence_test.dart
 * Description: Unit tests validating TransferQueueService orchestration, pause/resume lifecycles, and persistent queue states.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';

class _SpyDownloadQueue extends Fake implements DownloadQueueService {
  final pauseCalls = <String>[];
  final cancelCalls = <String>[];

  @override
  Future<void> pauseDownload(String fileId) async {
    pauseCalls.add(fileId);
  }

  @override
  Future<void> cancelDownload(String fileId) async {
    cancelCalls.add(fileId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TransferQueueService transferQueue;

  setUp(() {
    NotificationService.setMockInitialized(false);
    transferQueue = TransferQueueService.instance;
    transferQueue.clear();
  });

  group('TransferQueueService Lifecycle & Persistence Tests', () {
    test('TC-00: restores persisted download and share tasks explicitly', () {
      final now = DateTime(2026);
      transferQueue.loadFromPersistence(
        downloads: [
          DownloadJob(
            fileId: 'dl_1',
            name: 'video.mp4',
            mimeType: 'video/mp4',
            sizeMb: 50,
            progress: 0.25,
            status: 'downloading',
            addedAt: now,
          ),
          DownloadJob(
            fileId: 'dl_2',
            name: 'paused.pdf',
            mimeType: 'application/pdf',
            sizeMb: 2,
            progress: 0.5,
            status: 'paused',
            addedAt: now,
          ),
        ],
        shares: [
          WebShareJob(
            fileId: 'sh_1',
            name: 'archive.zip',
            mimeType: 'application/zip',
            sizeMb: 10,
            progress: 0.5,
            status: 'uploading',
            addedAt: now,
          ),
          WebShareJob(
            fileId: 'sh_done',
            name: 'done.zip',
            mimeType: 'application/zip',
            sizeMb: 1,
            status: 'completed',
            addedAt: now,
          ),
        ],
      );

      expect(transferQueue.tasks.length, equals(3));
      final dl1 = transferQueue.tasks.firstWhere((t) => t.id == 'dl_1');
      expect(dl1.type, equals(TransferType.download));
      expect(dl1.status, equals(TransferStatus.downloading));
      expect(dl1.progress, equals(0.25));
      final dl2 = transferQueue.tasks.firstWhere((t) => t.id == 'dl_2');
      expect(dl2.status, equals(TransferStatus.paused));
      final sh1 = transferQueue.tasks.firstWhere((t) => t.id == 'sh_1');
      expect(sh1.type, equals(TransferType.share));
      expect(sh1.status, equals(TransferStatus.sharing));
      expect(transferQueue.tasks.any((t) => t.id == 'sh_done'), isFalse);
    });

    test('TC-01: Adds tasks and notifies listenable', () {
      final task = TransferTask(
        id: 'file_001',
        name: 'video.mp4',
        type: TransferType.download,
        sizeMb: 50.0,
        addedAt: DateTime.now(),
        status: TransferStatus.pending,
      );

      transferQueue.addTask(task);

      expect(transferQueue.tasks.length, 1);
      expect(transferQueue.activeTasks.length, 1);
      expect(transferQueue.tasks.first.name, 'video.mp4');
    });

    test('TC-02: Updates task progress and status', () {
      final task = TransferTask(
        id: 'file_002',
        name: 'document.pdf',
        type: TransferType.upload,
        sizeMb: 10.0,
        addedAt: DateTime.now(),
        status: TransferStatus.preparing,
      );
      transferQueue.addTask(task);

      transferQueue.updateTask(
        'file_002',
        progress: 0.5,
        status: TransferStatus.uploading,
        currentStage: 'Uploading 50%…',
      );

      final updated = transferQueue.tasks.firstWhere((t) => t.id == 'file_002');
      expect(updated.progress, 0.5);
      expect(updated.status, TransferStatus.uploading);
      expect(updated.currentStage, 'Uploading 50%…');
    });

    test('TC-03: Pause and Resume transitions update task state cleanly', () {
      final task = TransferTask(
        id: 'file_003',
        name: 'archive.zip',
        type: TransferType.download,
        sizeMb: 100.0,
        addedAt: DateTime.now(),
        status: TransferStatus.downloading,
      );
      transferQueue.addTask(task);

      transferQueue.pauseTask('file_003');
      expect(transferQueue.isPaused('file_003'), isTrue);
      expect(transferQueue.tasks.first.status, TransferStatus.paused);

      transferQueue.resumeTask('file_003');
      expect(transferQueue.isPaused('file_003'), isFalse);
      expect(transferQueue.tasks.first.status, TransferStatus.downloading);
    });

    test(
        'TC-04: Cancellation marks task cancelled and removes from active tasks',
        () {
      final task = TransferTask(
        id: 'file_004',
        name: 'image.heic',
        type: TransferType.upload,
        sizeMb: 2.5,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      );
      transferQueue.addTask(task);

      transferQueue.cancelTask('file_004');
      expect(transferQueue.isCancelled('file_004'), isTrue);
      expect(transferQueue.activeTasks, isEmpty);
    });

    test('TC-05: Completed tasks are filtered out of activeTasks list', () {
      final task = TransferTask(
        id: 'file_005',
        name: 'song.mp3',
        type: TransferType.download,
        sizeMb: 5.0,
        addedAt: DateTime.now(),
        status: TransferStatus.downloading,
      );
      transferQueue.addTask(task);
      expect(transferQueue.activeTasks.length, 1);

      transferQueue.updateTask('file_005',
          progress: 1.0, status: TransferStatus.completed);
      expect(transferQueue.activeTasks, isEmpty);
      expect(transferQueue.tasks.length, 1);
      expect(transferQueue.tasks.first.status, TransferStatus.completed);
    });

    test(
        'TC-06: Status changes notify listeners immediately without throttling delay',
        () {
      final task = TransferTask(
        id: 'file_006',
        name: 'video.mov',
        type: TransferType.upload,
        sizeMb: 58.0,
        addedAt: DateTime.now(),
        status: TransferStatus.preparing,
      );
      transferQueue.addTask(task);

      var notificationCount = 0;
      transferQueue.tasksNotifier.addListener(() {
        notificationCount++;
      });

      // Status change to uploading must notify immediately
      transferQueue.updateTask('file_006', status: TransferStatus.uploading);
      expect(notificationCount, equals(1));

      // Stage change must notify immediately
      transferQueue.updateTask('file_006', currentStage: 'Uploading Part 1…');
      expect(notificationCount, equals(2));
    });

    test(
        'pausing or cancelling a share/upload task does not touch the download queue',
        () async {
      final spy = _SpyDownloadQueue();
      ServiceLocator.instance.setDownloadQueueForTesting(spy);
      ServiceLocator.instance.setInitializedForTesting(true);
      addTearDown(() {
        ServiceLocator.instance.setInitializedForTesting(false);
        transferQueue.clearAll();
      });
      transferQueue.addTask(TransferTask(
        id: 'shared_file',
        name: 'shared.bin',
        type: TransferType.share,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.downloading,
      ));
      transferQueue.addTask(TransferTask(
        id: 'upload_task',
        name: 'upload.bin',
        type: TransferType.upload,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ));
      transferQueue.addTask(TransferTask(
        id: 'download_task',
        name: 'download.bin',
        type: TransferType.download,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.downloading,
      ));

      transferQueue.pauseTask('shared_file');
      transferQueue.cancelTask('shared_file');
      transferQueue.pauseTask('upload_task');
      transferQueue.pauseTask('download_task');
      transferQueue.cancelTask('download_task');

      expect(spy.pauseCalls, equals(['download_task']));
      expect(spy.cancelCalls, equals(['download_task']));
    });

    test('clear resets throttle state and stops the active transfer session',
        () async {
      NotificationService.setMockInitialized(true);
      addTearDown(() async {
        await NotificationService.instance.stopTransferSession();
        NotificationService.setMockInitialized(false);
      });
      const taskId = 'file_clear';
      transferQueue.addTask(TransferTask(
        id: taskId,
        name: 'clear.bin',
        type: TransferType.download,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.downloading,
      ));
      expect(
        NotificationService.instance.isTransferSessionActive,
        isTrue,
        reason: 'an active transfer should start the foreground session',
      );
      transferQueue.updateTask(taskId, currentStage: 'Downloading…');

      transferQueue.clear();

      expect(
        NotificationService.instance.isTransferSessionActive,
        isFalse,
        reason: 'clear must stop the foreground service and wakelock',
      );

      transferQueue.addTask(TransferTask(
        id: taskId,
        name: 'clear.bin',
        type: TransferType.download,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.waiting,
      ));
      var emissions = 0;
      transferQueue.tasksNotifier.addListener(() {
        emissions++;
      });
      transferQueue.updateTask(taskId, progress: 0.001);

      expect(
        emissions,
        equals(1),
        reason: 'clear must drop emit-throttle timestamps for reused task ids',
      );
    });

    test('clearForAccountReset cancels active tasks until id is reused',
        () async {
      NotificationService.setMockInitialized(true);
      addTearDown(() async {
        await NotificationService.instance.stopTransferSession();
        NotificationService.setMockInitialized(false);
      });
      const activeId = 'active_before_logout';
      transferQueue.addTask(TransferTask(
        id: activeId,
        name: 'upload.bin',
        type: TransferType.upload,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ));

      transferQueue.clearForAccountReset();

      expect(transferQueue.tasks, isEmpty);
      expect(
        transferQueue.isCancelled(activeId),
        isTrue,
        reason: 'in-flight pipelines must see active tasks as cancelled',
      );
      expect(transferQueue.isCancelled('unknown_zip_task'), isFalse);

      transferQueue.addTask(TransferTask(
        id: activeId,
        name: 'upload.bin',
        type: TransferType.upload,
        sizeMb: 5,
        addedAt: DateTime.now(),
        status: TransferStatus.waiting,
      ));
      expect(transferQueue.isCancelled(activeId), isFalse);
    });

    test('TC-07: Computes continuous progress updates on task', () {
      final task = TransferTask(
        id: 'file_007',
        name: 'data.bin',
        type: TransferType.upload,
        sizeMb: 100.0,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      );
      transferQueue.addTask(task);

      // Micro progress update: 10% done
      transferQueue.updateTask('file_007', progress: 0.10);
      final current = transferQueue.tasks.firstWhere((t) => t.id == 'file_007');
      expect(current.progress, closeTo(0.10, 0.001));
    });
  });
}
