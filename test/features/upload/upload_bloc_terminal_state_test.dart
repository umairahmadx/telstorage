/*
 * File: upload_bloc_terminal_state_test.dart
 * Description: Automated reproduction test verifying UploadBloc fails to mark
 * tasks as failed in TransferQueueService when files are inaccessible or fail.
 */

import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';

class _FakeUploadService implements UploadService {
  _FakeUploadService();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SelectiveUploadService implements UploadService {
  final Duration failDelay;
  final Duration successDelay;

  _SelectiveUploadService({
    this.failDelay = Duration.zero,
    this.successDelay = Duration.zero,
  });

  @override
  Future<Result<Map<String, dynamic>>> uploadFile(
    Uint8List? bytes,
    String name,
    String? folderId,
    Function(double progress, String status) onProgress, {
    String? filePath,
    int? fileLength,
    bool skipGlobalMetadataUpdate = false,
    bool suppressCompletionNotification = false,
    String? taskId,
    String? precomputedHash,
    Uint8List? precomputedThumbnailBytes,
    String? thumbnailExtension,
  }) async {
    if (name.startsWith('fail')) {
      await Future<void>.delayed(failDelay);
      return const Failure(UnknownFailure('boom'));
    }
    await Future<void>.delayed(successDelay);
    return Success({'file_id': 'ok_$name', 'name': name});
  }

  @override
  Future<void> commitUploadBatch(
      List<Map<String, dynamic>> completedFiles) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CancelledUploadService implements UploadService {
  @override
  Future<Result<Map<String, dynamic>>> uploadFile(
    Uint8List? bytes,
    String name,
    String? folderId,
    Function(double progress, String status) onProgress, {
    String? filePath,
    int? fileLength,
    bool skipGlobalMetadataUpdate = false,
    bool suppressCompletionNotification = false,
    String? taskId,
    String? precomputedHash,
    Uint8List? precomputedThumbnailBytes,
    String? thumbnailExtension,
  }) async =>
      const Failure(CancelledFailure());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _FakeUploadService fakeUploadService;
  late UploadBloc bloc;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('upload_bloc_repro_');
    fakeUploadService = _FakeUploadService();
    ServiceLocator.instance.setUploadServiceForTesting(fakeUploadService);
    ServiceLocator.instance.setInitializedForTesting(true);
    NotificationService.setMockInitialized(true);
    Connectivity.mockConnectionStatus = true;
    TransferQueueService.instance.clearAll();
    bloc = UploadBloc();
  });

  tearDown(() async {
    await bloc.close();
    Connectivity.mockConnectionStatus = null;
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('UploadBloc Terminal State Reproduction', () {
    test('inaccessible file must update TransferQueueService status to failed',
        () async {
      final task = UploadTask(
        id: 'backup_repro_task_1',
        path: '${tempDir.path}/non_existent_file.jpg',
        name: 'non_existent_file.jpg',
        size: 2048,
      );

      // Add task to bloc
      bloc.add(AddUploads([task]));

      // Allow the bloc to process ProcessNextUpload and checkFileExists
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // Assert that TransferQueueService task is updated to TransferStatus.failed
      final queued = TransferQueueService.instance.tasks
          .firstWhere((t) => t.id == task.id);

      // In current un-fixed code, this assertion FAILS because the status
      // remains TransferStatus.waiting!
      expect(
        queued.status,
        TransferStatus.failed,
        reason:
            'Task in TransferQueueService must transition to TransferStatus.failed when file is inaccessible',
      );
    });

    test('cancelled upload result must keep cancelled status instead of failed',
        () async {
      ServiceLocator.instance
          .setUploadServiceForTesting(_CancelledUploadService());
      final task = UploadTask(
        id: 'cancel_upload_task_1',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        name: 'cancel.bin',
        size: 4,
      );

      bloc.add(AddUploads([task]));
      await Future<void>.delayed(const Duration(milliseconds: 250));

      final queued = TransferQueueService.instance.tasks
          .firstWhere((t) => t.id == task.id);
      expect(queued.status, TransferStatus.cancelled);
    });

    test('cancelling the last queued upload while offline clears waiting state',
        () async {
      Connectivity.mockConnectionStatus = false;
      final task = UploadTask(
        id: 'offline_cancel_task',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        name: 'offline.bin',
        size: 4,
      );

      bloc.add(AddUploads([task]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bloc.state, isA<UploadWaitingForNetwork>());

      bloc.add(CancelUploadTask(task.id));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(bloc.state, isNot(isA<UploadWaitingForNetwork>()));
      expect(bloc.state, isA<UploadSuccess>());
    });

    test('single failed upload keeps terminal UploadSingleError state',
        () async {
      ServiceLocator.instance
          .setUploadServiceForTesting(_SelectiveUploadService());
      final task = UploadTask(
        id: 'terminal_fail_single',
        bytes: Uint8List.fromList([1, 2, 3]),
        name: 'fail_single.bin',
        size: 3,
      );

      bloc.add(AddUploads([task]));
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(bloc.state, isA<UploadSingleError>());
      final error = bloc.state as UploadSingleError;
      expect(error.fileName, 'fail_single.bin');
      expect(error.message, contains('boom'));
    });

    test('mixed batch keeps failure state instead of reporting success',
        () async {
      ServiceLocator.instance.setUploadServiceForTesting(
        _SelectiveUploadService(
          failDelay: const Duration(milliseconds: 20),
          successDelay: const Duration(milliseconds: 120),
        ),
      );
      final failed = UploadTask(
        id: 'terminal_fail_mixed',
        bytes: Uint8List.fromList([1, 2, 3]),
        name: 'fail_mixed.bin',
        size: 3,
      );
      final succeeded = UploadTask(
        id: 'terminal_ok_mixed',
        bytes: Uint8List.fromList([4, 5, 6]),
        name: 'ok_mixed.bin',
        size: 3,
      );

      bloc.add(AddUploads([failed, succeeded]));
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(
        bloc.state,
        anyOf(isA<UploadError>(), isA<UploadSingleError>()),
      );
      final message = switch (bloc.state) {
        UploadError(:final message) => message,
        UploadSingleError(:final message) => message,
        _ => '',
      };
      expect(message, contains('boom'));
    });

    test('failed upload only marks the matching task when names repeat',
        () async {
      final now = DateTime.now();
      TransferQueueService.instance.addTask(TransferTask(
        id: 'dup_fail_task',
        name: 'same.jpg',
        type: TransferType.upload,
        sizeMb: 1.0,
        addedAt: now,
        status: TransferStatus.uploading,
      ));
      TransferQueueService.instance.addTask(TransferTask(
        id: 'dup_other_task',
        name: 'same.jpg',
        type: TransferType.upload,
        sizeMb: 1.0,
        addedAt: now,
        status: TransferStatus.uploading,
      ));

      bloc.add(UploadFailed(
        'upload failed',
        fileName: 'same.jpg',
        taskId: 'dup_fail_task',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final tasks = TransferQueueService.instance.tasks;
      expect(
        tasks.firstWhere((t) => t.id == 'dup_fail_task').status,
        TransferStatus.failed,
      );
      expect(
        tasks.firstWhere((t) => t.id == 'dup_other_task').status,
        TransferStatus.uploading,
      );
    });
  });
}
