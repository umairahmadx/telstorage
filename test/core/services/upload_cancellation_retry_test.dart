/*
 * File: upload_cancellation_retry_test.dart
 * Description: Regression tests ensuring user-cancelled uploads are not retried.
 */

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_retry.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/transfer_concurrency_coordinator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _FakeHiveService extends Fake implements HiveService {
  final List<FileRecord> saved = [];

  @override
  List<FileRecord> get allFiles => saved;

  @override
  Future<void> saveFile(FileRecord file) async => saved.add(file);
}

class _FakeMetadataService extends Fake implements MetadataService {}

class _CancellingTelegramService extends Fake implements TelegramService {
  _CancellingTelegramService(this.taskId);

  final String taskId;
  int uploadCalls = 0;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    TransferQueueService.instance.updateTask(
      taskId,
      status: TransferStatus.cancelled,
    );
    throw Exception('Upload cancelled by user');
  }
}

class _CancelAfterPayloadUploadTelegram extends Fake
    implements TelegramService {
  _CancelAfterPayloadUploadTelegram(this.taskId);

  final String taskId;
  int uploadCalls = 0;
  final List<int> deletedMessageIds = [];

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    if (uploadCalls == 2) {
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.cancelled,
      );
    }
    return {'message_id': uploadCalls, 'file_id': 'file_$uploadCalls'};
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds);
  }
}

class _GatedSaveHiveService extends _FakeHiveService {
  final Completer<void> saveGate = Completer<void>();
  bool saveStarted = false;

  @override
  Future<void> saveFile(FileRecord file) async {
    saveStarted = true;
    await saveGate.future;
    await super.saveFile(file);
  }
}

class _RecordingTelegram extends Fake implements TelegramService {
  int uploadCalls = 0;
  final List<String> uploadedNames = [];
  final List<int> deletedMessageIds = [];

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    uploadedNames.add(filename);
    return {'message_id': uploadCalls, 'file_id': 'file_$uploadCalls'};
  }

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds);
  }
}

class _PauseDuringPayloadTelegram extends Fake implements TelegramService {
  _PauseDuringPayloadTelegram(this.taskId);

  final String taskId;
  int uploadCalls = 0;
  TransferStatus? statusAfterPausedProgress;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    if (filename == 'blob.bin') {
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.paused,
      );
      onSendProgress?.call(50, 100);
      statusAfterPausedProgress = TransferQueueService.instance.tasks
          .firstWhere((task) => task.id == taskId)
          .status;
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.uploading,
      );
    }
    return {'message_id': uploadCalls, 'file_id': 'file_$uploadCalls'};
  }
}

void main() {
  tearDown(() {
    Connectivity.mockConnectionStatus = null;
    TransferQueueService.instance.clearAll();
    TransferConcurrencyCoordinator.instance.reset();
  });

  test('UploadService does not retry a user-cancelled upload', () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'cancel_retry_task';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ),
    );
    final telegram = _CancellingTelegramService(taskId);
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      _FakeHiveService(),
    );

    final result = await service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
    );

    expect(result, isA<Failure<Map<String, dynamic>>>());
    expect((result as Failure<Map<String, dynamic>>).failure,
        isA<CancelledFailure>());
    expect(telegram.uploadCalls, equals(1));
  });

  test('cancellation after payload upload stops before metadata commit',
      () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'cancel_after_payload';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ),
    );
    final telegram = _CancelAfterPayloadUploadTelegram(taskId);
    final hive = _FakeHiveService();
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      hive,
    );

    final result = await service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
      precomputedThumbnailBytes: Uint8List.fromList([5, 6, 7]),
      thumbnailExtension: 'jpg',
    );

    expect(result, isA<Failure<Map<String, dynamic>>>());
    expect((result as Failure<Map<String, dynamic>>).failure,
        isA<CancelledFailure>());
    expect(telegram.uploadCalls, equals(2));
    expect(telegram.deletedMessageIds, containsAll([1, 2]));
    expect(hive.saved, isEmpty);
    final task = TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == taskId);
    expect(task.status, equals(TransferStatus.cancelled));
  });

  test('late cancellation during local commit does not orphan indexed file',
      () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'cancel_during_hive_save';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ),
    );
    final telegram = _RecordingTelegram();
    final hive = _GatedSaveHiveService();
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      hive,
    );

    final uploadFuture = service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
      precomputedThumbnailBytes: Uint8List.fromList([5, 6, 7]),
      thumbnailExtension: 'jpg',
      skipGlobalMetadataUpdate: true,
      suppressCompletionNotification: true,
    );
    for (var i = 0; i < 100 && !hive.saveStarted; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(hive.saveStarted, isTrue);

    TransferQueueService.instance.updateTask(
      taskId,
      status: TransferStatus.cancelled,
    );
    hive.saveGate.complete();

    final result = await uploadFuture;

    expect(result, isA<Success<Map<String, dynamic>>>());
    expect(hive.saved.map((file) => file.fileId), contains(taskId));
    expect(
      telegram.deletedMessageIds,
      isEmpty,
      reason: 'remote chunks must not be deleted after local commit starts',
    );
    final task = TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == taskId);
    expect(task.status, equals(TransferStatus.completed));
  });

  test('upload progress does not overwrite paused status', () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'pause_progress_task';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ),
    );
    final telegram = _PauseDuringPayloadTelegram(taskId);
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      _FakeHiveService(),
    );

    final result = await service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
      precomputedThumbnailBytes: Uint8List.fromList([5, 6, 7]),
      thumbnailExtension: 'jpg',
      skipGlobalMetadataUpdate: true,
      suppressCompletionNotification: true,
    );

    expect(result, isA<Success<Map<String, dynamic>>>());
    expect(telegram.statusAfterPausedProgress, equals(TransferStatus.paused));
    expect(telegram.uploadCalls, equals(3));
  });

  test('paused upload waits before starting network uploads', () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'paused_start_task';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.paused,
      ),
    );
    final telegram = _RecordingTelegram();
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      _FakeHiveService(),
    );

    final uploadFuture = service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
      precomputedThumbnailBytes: Uint8List.fromList([5, 6, 7]),
      thumbnailExtension: 'jpg',
      skipGlobalMetadataUpdate: true,
      suppressCompletionNotification: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(telegram.uploadCalls, equals(0));

    TransferQueueService.instance.resumeTask(taskId);
    final result = await uploadFuture.timeout(const Duration(seconds: 4));

    expect(result, isA<Success<Map<String, dynamic>>>());
    expect(telegram.uploadedNames, contains('blob.bin'));
    final task = TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == taskId);
    expect(task.status, equals(TransferStatus.completed));
  });

  test('upload returns failure when coordinator resets while waiting',
      () async {
    Connectivity.mockConnectionStatus = true;
    const taskId = 'coordinator_reset_upload';
    TransferQueueService.instance.addTask(
      TransferTask(
        id: taskId,
        name: 'blob.bin',
        type: TransferType.upload,
        sizeMb: 0.001,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ),
    );
    final coordinator = TransferConcurrencyCoordinator.instance;
    coordinator.reset();
    coordinator.setMaxConcurrentForTesting(1);
    coordinator.acquire();
    final telegram = _RecordingTelegram();
    final service = UploadService(
      telegram,
      _FakeMetadataService(),
      _FakeHiveService(),
    );

    final uploadFuture = service.uploadFile(
      Uint8List.fromList([1, 2, 3, 4]),
      'blob.bin',
      null,
      (_, __) {},
      taskId: taskId,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(telegram.uploadCalls, isZero);

    coordinator.reset();
    final result = await uploadFuture.timeout(const Duration(seconds: 2));

    expect(result, isA<Failure<Map<String, dynamic>>>());
    expect(telegram.uploadCalls, isZero);
  });

  test('retryTelegramRequest does not retry cancellation exceptions', () async {
    var calls = 0;
    await expectLater(
      () => retryTelegramRequest<void>(() async {
        calls++;
        throw Exception('Share cancelled by user');
      }),
      throwsA(isA<Exception>()),
    );
    expect(calls, equals(1));
  });
}
