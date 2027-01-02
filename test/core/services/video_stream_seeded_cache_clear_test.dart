/*
 * File: video_stream_seeded_cache_clear_test.dart
 * Description: Regression test ensuring unregistering a video clears seeded metadata so a later playback resolves fresh chunk metadata.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/chunk_info.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/video_chunk_cache_manager.dart';
import 'package:telstorage/core/services/video_stream_server.dart';

class _FakeTelegram extends TelegramService {
  final Map<String, Uint8List> files = {};
  final List<String> downloadedFileIds = [];

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    downloadedFileIds.add(fileId);
    final data = files[fileId];
    if (data == null) throw StateError('Missing file $fileId');
    return data;
  }

  @override
  Future<Stream<List<int>>> streamByFileId(
    String fileId, {
    RequestPriority priority = RequestPriority.immediate,
    int? startByte,
    int? endByte,
    CancelToken? cancelToken,
  }) async {
    final data = await downloadByFileId(fileId, priority);
    final start = startByte ?? 0;
    final end = (endByte != null && endByte + 1 < data.length)
        ? endByte + 1
        : data.length;
    return Stream.value(data.sublist(start, end));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late VideoStreamServer server;

  setUp(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('seeded_cache_clear_');
    VideoChunkCacheManager.instance.setBaseDirForTesting(tempDir);
    server = VideoStreamServer.instance;
  });

  tearDown(() async {
    await server.stop();
    ServiceLocator.instance.setInitializedForTesting(false);
    VideoChunkCacheManager.instance.setBaseDirForTesting(null);
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('unregisterFile clears seeded metadata for later playback', () async {
    final payload = Uint8List.fromList(List.generate(64, (i) => i + 1));
    final record = FileRecord(
      fileId: 'seeded_video_1',
      name: 'seeded.mp4',
      metadataMessageId: 10,
      metadataFileId: 'meta_fresh',
      sizeMb: payload.length / (1024 * 1024),
      mimeType: 'video/mp4',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );
    final metadataJson = jsonEncode({
      'file_id': record.fileId,
      'name': record.name,
      'size_mb': record.sizeMb,
      'chunk_count': 1,
      'chunks': [
        {
          'index': 1,
          'message_id': 20,
          'file_id': 'fresh_chunk',
          'size_mb': record.sizeMb,
        }
      ],
    });
    final fakeTelegram = _FakeTelegram();
    fakeTelegram.files['meta_fresh'] =
        Uint8List.fromList(utf8.encode(metadataJson));
    fakeTelegram.files['fresh_chunk'] = payload;
    ServiceLocator.instance.setTelegramForTesting(fakeTelegram);
    ServiceLocator.instance.setInitializedForTesting(true);

    server.seedMetadata(record.fileId, {
      1: ChunkInfo(
        index: 1,
        messageId: 1,
        fileId: 'stale_chunk',
        sizeMb: record.sizeMb,
      ),
    });
    final firstHandle = server.registerFile(record);
    firstHandle.dispose();

    final secondHandle = server.registerFile(record);
    await server.start();
    final client = HttpClient();
    try {
      final request = await client
          .getUrl(Uri.parse(server.getStreamUrl(record.fileId, record.name)));
      final response = await request.close();
      expect(response.statusCode, equals(HttpStatus.ok));
      final received =
          await response.fold<List<int>>([], (p, e) => p..addAll(e));
      expect(received, equals(payload));
      expect(fakeTelegram.downloadedFileIds, contains('meta_fresh'));
      expect(fakeTelegram.downloadedFileIds, isNot(contains('stale_chunk')));
    } finally {
      secondHandle.dispose();
      client.close();
    }
  });
}
