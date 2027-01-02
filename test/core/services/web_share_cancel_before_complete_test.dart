/*
 * File: web_share_cancel_before_complete_test.dart
 * Description: Regression test ensuring a cancelled multipart share does not finalize its remote upload.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';

class _CancelOnPartUploadAdapter implements HttpClientAdapter {
  _CancelOnPartUploadAdapter(this.taskId);

  final String taskId;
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
          'type': 'multipart',
          'r2_key': 'r2/file',
          'owner_token': 'owner',
          'upload_id': 'upload-1',
          'part_size': 4,
          'total_parts': 1,
          'initial_urls': {'1': 'https://upload.example/part1'},
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.method == 'PUT') {
      TransferQueueService.instance.updateTask(
        taskId,
        status: TransferStatus.cancelled,
      );
      return ResponseBody.fromString(
        '',
        200,
        headers: {
          'etag': ['etag-1'],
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(TransferQueueService.instance.clearAll);

  test('cancelled final multipart part does not call complete-multipart',
      () async {
    const taskId = 'share-cancel-final-part';
    TransferQueueService.instance.addTask(TransferTask(
      id: taskId,
      name: 'archive.zip',
      type: TransferType.share,
      sizeMb: 0.1,
      addedAt: DateTime.now(),
      status: TransferStatus.sharing,
    ));
    final adapter = _CancelOnPartUploadAdapter(taskId);
    final dio = Dio(BaseOptions(baseUrl: 'https://storage.to/api'));
    dio.httpClientAdapter = adapter;
    final client = WebShareApiClient(dio: dio);

    await expectLater(
      client.uploadToStorageTo(
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        transferId: taskId,
        filename: 'archive.zip',
        mimeType: 'application/zip',
        visitorToken: 'visitor-token',
        onProgress: (_) {},
      ),
      throwsA(isA<Exception>()),
    );

    expect(adapter.requests.any((r) => r.contains('/part1')), isTrue);
    expect(
      adapter.requests.any((r) => r.contains('/upload/complete-multipart')),
      isFalse,
    );
    expect(adapter.requests.any((r) => r.contains('/upload/confirm')), isFalse);
  });
}
