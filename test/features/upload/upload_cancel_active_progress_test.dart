/*
 * File: upload_cancel_active_progress_test.dart
 * Description: Regression test ensuring cancelling an in-flight upload keeps the batch total count accurate for remaining queued uploads.
 */

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';

class _GatedUploadService implements UploadService {
  final Map<String, Completer<Result<Map<String, dynamic>>>> _gates = {};
  final List<String> started = [];

  Completer<Result<Map<String, dynamic>>> _gateFor(String name) =>
      _gates.putIfAbsent(name, Completer.new);

  void complete(String name, Result<Map<String, dynamic>> result) {
    final gate = _gateFor(name);
    if (!gate.isCompleted) gate.complete(result);
  }

  void completeAllSuccess() {
    for (final entry in _gates.entries) {
      if (!entry.value.isCompleted) {
        entry.value.complete(
          Success({'file_id': 'ok_${entry.key}', 'name': entry.key}),
        );
      }
    }
  }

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
  }) {
    started.add(name);
    return _gateFor(name).future;
  }

  @override
  Future<void> commitUploadBatch(
      List<Map<String, dynamic>> completedFiles) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

UploadTask _task(String id, String name) => UploadTask(
      id: id,
      bytes: Uint8List.fromList([1, 2, 3]),
      name: name,
      size: 3,
    );

Future<bool> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return condition();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _GatedUploadService fakeUploadService;
  late UploadBloc bloc;

  setUp(() {
    fakeUploadService = _GatedUploadService();
    ServiceLocator.instance.setUploadServiceForTesting(fakeUploadService);
    ServiceLocator.instance.setInitializedForTesting(true);
    NotificationService.setMockInitialized(true);
    Connectivity.mockConnectionStatus = true;
    TransferQueueService.instance.clearAll();
    bloc = UploadBloc();
  });

  tearDown(() async {
    fakeUploadService.completeAllSuccess();
    await Future<void>.delayed(Duration.zero);
    await bloc.close();
    Connectivity.mockConnectionStatus = null;
  });

  test(
      'cancelling an active upload keeps the queued upload progress denominator',
      () async {
    final tasks = [
      _task('cancel_active_1', 'one.bin'),
      _task('cancel_active_2', 'two.bin'),
      _task('cancel_active_3', 'three.bin'),
      _task('cancel_queued_4', 'queued.bin'),
    ];
    final states = <UploadState>[];
    final subscription = bloc.stream.listen(states.add);

    bloc.add(AddUploads(tasks));
    expect(
      await _waitUntil(() => fakeUploadService.started.length == 3),
      isTrue,
    );

    final activeName = fakeUploadService.started.first;
    final activeTask = tasks.firstWhere((t) => t.name == activeName);
    final queuedTask =
        tasks.firstWhere((t) => !fakeUploadService.started.contains(t.name));

    bloc.add(CancelUploadTask(activeTask.id));
    expect(
      await _waitUntil(
          () => TransferQueueService.instance.isCancelled(activeTask.id)),
      isTrue,
    );
    fakeUploadService.complete(activeName, const Failure(CancelledFailure()));

    expect(
      await _waitUntil(
        () => states
            .whereType<UploadInProgress>()
            .any((state) => state.fileName == queuedTask.name),
      ),
      isTrue,
    );
    final queuedProgress = states
        .whereType<UploadInProgress>()
        .lastWhere((state) => state.fileName == queuedTask.name);
    expect(queuedProgress.totalCount, equals(4));
    expect(queuedProgress.completedCount, equals(1));

    await subscription.cancel();
  });
}
