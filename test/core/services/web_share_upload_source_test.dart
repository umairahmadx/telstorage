/*
 * File: web_share_upload_source_test.dart
 * Description: Unit tests for byte-backed and file-backed storage.to upload sources used on web and native.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/web_share_upload_source.dart';

class _CapturingAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    return ResponseBody.fromString('', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('BytesWebShareUploadSource exposes length and ranged views', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
    final source = BytesWebShareUploadSource(bytes);

    expect(await source.length(), 6);
    expect(await source.readRange(2, 3), Uint8List.fromList([3, 4, 5]));
    expect(await source.readRange(5, 10), Uint8List.fromList([6]));
    await source.dispose();
  });

  test('BytesWebShareUploadSource uploads the byte payload directly', () async {
    final dio = Dio();
    final adapter = _CapturingAdapter();
    dio.httpClientAdapter = adapter;
    final source = BytesWebShareUploadSource(Uint8List.fromList([9, 8, 7]));
    var progress = 0.0;

    await source.uploadSingle(
      dio,
      uploadUrl: 'https://upload.example/put',
      mimeType: 'application/zip',
      fileSize: 3,
      timeout: const Duration(seconds: 5),
      onProgress: (pct) => progress = pct,
    );

    expect(adapter.lastOptions?.method, 'PUT');
    expect(adapter.lastOptions?.data, isA<Uint8List>());
    expect((adapter.lastOptions?.data as Uint8List).length, 3);
    expect(
      adapter.lastOptions?.headers[Headers.contentLengthHeader]?.toString(),
      '3',
    );
    expect(progress, inInclusiveRange(0.0, 1.0));
  });

  test('FileWebShareUploadSource reads ranges and closes its handle', () async {
    final dir = await Directory.systemTemp.createTemp('share_source_test_');
    final file = File('${dir.path}/payload.bin');
    await file.writeAsBytes([1, 2, 3, 4, 5]);
    final source = FileWebShareUploadSource(file);
    try {
      expect(await source.length(), 5);
      expect(await source.readRange(1, 2), Uint8List.fromList([2, 3]));
    } finally {
      await source.dispose();
      await dir.delete(recursive: true);
    }
  });
}
