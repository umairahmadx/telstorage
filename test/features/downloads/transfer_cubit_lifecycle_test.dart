/*
 * File: transfer_cubit_lifecycle_test.dart
 * Description: Regression tests for TransferCubit async completion after disposal.
 */

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/viewmodel/downloads_view_model.dart';

class _NoopDownloadService extends Fake implements DownloadService {}

class _FailingGatedDownloadQueue extends DownloadQueueService {
  _FailingGatedDownloadQueue() : super(_NoopDownloadService(), 'unused_box');

  final Completer<void> gate = Completer<void>();

  @override
  Future<void> deleteJobAndLocalFile(String fileId) async {
    await gate.future;
    throw Exception('delete failed');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deleteDownloadedFile failure after close does not emit', () async {
    final queue = _FailingGatedDownloadQueue();
    ServiceLocator.instance.setDownloadQueueForTesting(queue);
    final cubit = TransferCubit();

    final deleteFuture = cubit.deleteDownloadedFile('missing');
    await cubit.close();
    queue.gate.complete();

    await expectLater(deleteFuture, completes);
  });
}
