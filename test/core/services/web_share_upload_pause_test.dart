/*
 * File: web_share_upload_pause_test.dart
 * Description: Regression tests ensuring paused web share uploads wait for resume at upload boundaries.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';

class _PausingSingleUploadAdapter implements HttpClientAdapter {
  _PausingSingleUploadAdapter(this.taskId, {this.pauseOnPut = false});

  final String taskId;
  final bool pauseOnPut;
  final List<String> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requests.add('${options.method} $path');
    if (path.contains('/upload/init')) {
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'type': 'single',
          'r2_key': 'r2/file',
          'owner_token': 'owner',
          'upload_url': 'https://upload.example/single',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.method == 'PUT') {
      if (pauseOnPut) {
        TransferQueueService.instance.updateTask(
          taskId,
          status: TransferStatus.paused,
        );
      }
      return ResponseBody.fromString('', 200);
    }
    if (path.contains('/upload/confirm')) {
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'owner_token': 'owner-token',
          'file': {
            'id': 'share-1',
            'url': 'https://storage.to/s/share-1',
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'success': true}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

WebShareApiClient _clientFor(_PausingSingleUploadAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://storage.to/api'));
  dio.httpClientAdapter = adapter;
  return WebShareApiClient(dio: dio);
}

void _addShareTask(String taskId, TransferStatus status) {
  TransferQueueService.instance.addTask(TransferTask(
    id: taskId,
    name: 'archive.zip',
    type: TransferType.share,
    sizeMb: 0.1,
    addedAt: DateTime.now(),
    status: status,
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(TransferQueueService.instance.clearAll);

  test('paused single share upload waits before initialization until resumed',
      () async {
    const taskId = 'share-paused-before-start';
    _addShareTask(taskId, TransferStatus.paused);
    final adapter = _PausingSingleUploadAdapter(taskId);
    final client = _clientFor(adapter);

    final uploadFuture = client.uploadToStorageTo(
      bytes: Uint8List.fromList([1, 2, 3, 4]),
      transferId: taskId,
      filename: 'archive.zip',
      mimeType: 'application/zip',
      visitorToken: 'visitor-token',
      onProgress: (_) {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(adapter.requests, isEmpty);

    TransferQueueService.instance.resumeTask(taskId);
    final result = await uploadFuture.timeout(const Duration(seconds: 4));

    expect(result['share_url'], equals('https://storage.to/s/share-1'));
    expect(
        adapter.requests,
        equals([
          'POST /api/upload/init',
          'PUT /single',
          'POST /api/upload/confirm',
        ]));
  });

  test('single share upload paused during transfer waits before confirm',
      () async {
    const taskId = 'share-paused-before-confirm';
    _addShareTask(taskId, TransferStatus.sharing);
    final adapter = _PausingSingleUploadAdapter(taskId, pauseOnPut: true);
    final client = _clientFor(adapter);

    final uploadFuture = client.uploadToStorageTo(
      bytes: Uint8List.fromList([1, 2, 3, 4]),
      transferId: taskId,
      filename: 'archive.zip',
      mimeType: 'application/zip',
      visitorToken: 'visitor-token',
      onProgress: (_) {},
    );
    for (var i = 0;
        i < 100 && !adapter.requests.any((r) => r.startsWith('PUT'));
        i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(adapter.requests.any((r) => r.startsWith('PUT')), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      adapter.requests.any((r) => r.contains('/upload/confirm')),
      isFalse,
    );

    TransferQueueService.instance.resumeTask(taskId);
    final result = await uploadFuture.timeout(const Duration(seconds: 4));

    expect(result['share_url'], equals('https://storage.to/s/share-1'));
    expect(
      adapter.requests.where((r) => r.contains('/upload/confirm')),
      hasLength(1),
    );
  });
}
