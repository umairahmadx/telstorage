/*
 * File: web_share_api_delete_test.dart
 * Description: Regression tests for storage.to share deletion API response handling.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.body);

  final Map<String, dynamic> body;
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    return ResponseBody.fromString(
      jsonEncode(body),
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
  test('deleteShareRemote throws when API reports success false', () async {
    final adapter = _StubAdapter({'success': false, 'error': 'forbidden'});
    final dio = Dio(BaseOptions(baseUrl: 'https://storage.to/api'))
      ..httpClientAdapter = adapter;
    final client = WebShareApiClient(dio: dio);

    await expectLater(
      () => client.deleteShareRemote('remote-id', 'owner-token'),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('forbidden'),
        ),
      ),
    );
    expect(adapter.requests, 1);
  });

  test('deleteShareRemote completes when API reports success true', () async {
    final adapter = _StubAdapter({'success': true});
    final dio = Dio(BaseOptions(baseUrl: 'https://storage.to/api'))
      ..httpClientAdapter = adapter;
    final client = WebShareApiClient(dio: dio);

    await client.deleteShareRemote('remote-id', 'owner-token');
    expect(adapter.requests, 1);
  });
}
