import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/chunk_info.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/in_flight_chunk_registry.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/video_chunk_cache_manager.dart';
import 'package:telstorage/core/services/video_stream_pipeliner.dart';

class _GatedStreamTelegramService extends Fake implements TelegramService {
  int streamCalls = 0;
  final firstStarted = Completer<void>();
  final allowFirstStream = Completer<void>();
  final firstController = StreamController<List<int>>();

  @override
  Future<Stream<List<int>>> streamByFileId(
    String fileId, {
    RequestPriority priority = RequestPriority.normal,
    int? startByte,
    int? endByte,
    CancelToken? cancelToken,
  }) async {
    streamCalls++;
    if (streamCalls == 1) {
      if (!firstStarted.isCompleted) firstStarted.complete();
      await allowFirstStream.future;
      return firstController.stream;
    }
    return const Stream<List<int>>.empty();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pipeliner_test_');
    VideoChunkCacheManager.instance.setBaseDirForTesting(tempDir);
  });

  tearDown(() async {
    VideoChunkCacheManager.instance.setBaseDirForTesting(null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
      'pipeChunkRange resolves as soon as requested slice is written without waiting for full stream to end',
      () async {
    final pipeliner = VideoStreamPipeliner();
    final streamController = StreamController<List<int>>();

    pipeliner.setStreamFetcherForTesting((fileId, chunkIndex) {
      return streamController.stream;
    });

    final record = FileRecord(
      fileId: 'test_file_id',
      name: 'video.mp4',
      metadataMessageId: 0,
      sizeMb: 50.0,
      mimeType: 'video/mp4',
      uploadedAt: DateTime.now(),
      chunkCount: 3,
      sha256Hash: 'dummy',
    );

    final outputSink = StreamController<List<int>>();
    outputSink.stream.listen((_) {});

    // Requesting bytes 0 to 1024 (1 KB slice of chunk 0)
    final pipeFuture = pipeliner.pipeChunkRange(
      record: record,
      chunkIndex: 0,
      sliceStart: 0,
      sliceEnd: 1024,
      output: outputSink,
    );

    // Allow pipeChunkRange async setup to register subscription
    await pumpEventQueue();
    streamController.add(Uint8List(2048));

    final bytesWritten = await pipeFuture.timeout(const Duration(seconds: 1));
    expect(bytesWritten, equals(1024));

    await streamController.close();
    await outputSink.close();
  });

  test(
      'releases in-flight task and cancels stream when a partial slice finishes early',
      () async {
    final pipeliner = VideoStreamPipeliner();
    final streamController = StreamController<List<int>>();

    pipeliner.setStreamFetcherForTesting((fileId, chunkIndex) {
      return streamController.stream;
    });

    final record = FileRecord(
      fileId: 'partial_slice_file',
      name: 'video.mp4',
      metadataMessageId: 0,
      sizeMb: 50.0,
      mimeType: 'video/mp4',
      uploadedAt: DateTime.now(),
      chunkCount: 3,
      sha256Hash: 'dummy',
    );

    final outputSink = StreamController<List<int>>();
    outputSink.stream.listen((_) {});

    final pipeFuture = pipeliner.pipeChunkRange(
      record: record,
      chunkIndex: 0,
      sliceStart: 0,
      sliceEnd: 1024,
      output: outputSink,
    );

    await pumpEventQueue();
    streamController.add(Uint8List(2048));

    final bytesWritten = await pipeFuture.timeout(const Duration(seconds: 1));
    expect(bytesWritten, equals(1024));
    expect(InFlightChunkRegistry.instance.get(record.fileId, 0), isNull);
    expect(streamController.hasListener, isFalse);

    await streamController.close();
    await outputSink.close();
  });

  test('failed chunk cache commit removes the temporary cache file', () async {
    final pipeliner = VideoStreamPipeliner();
    final record = FileRecord(
      fileId: 'stale_tmp_file',
      name: 'video.mp4',
      metadataMessageId: 0,
      sizeMb: 0.001,
      mimeType: 'video/mp4',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'dummy',
    );
    pipeliner.setStreamFetcherForTesting((fileId, chunkIndex) {
      final safeId = VideoChunkCacheManager.sanitizeFileId(fileId);
      Directory('${tempDir.path}/video_chunks/$safeId/chunk_$chunkIndex.part')
          .createSync(recursive: true);
      return Stream.value(Uint8List(2048));
    });
    final outputSink = StreamController<List<int>>();
    outputSink.stream.listen((_) {});

    final written = await pipeliner
        .pipeChunkRange(
          record: record,
          chunkIndex: 0,
          sliceStart: 0,
          sliceEnd: 2048,
          output: outputSink,
        )
        .timeout(const Duration(seconds: 2));

    expect(written, equals(2048));
    final chunkDir =
        await VideoChunkCacheManager.instance.getChunkDir(record.fileId);
    final leftoverTemps = chunkDir
        .listSync()
        .whereType<File>()
        .where((entity) => entity.path.endsWith('.tmp'))
        .toList();
    expect(
      leftoverTemps,
      isEmpty,
      reason: 'Failed cache commit must delete its temporary chunk file',
    );
    await outputSink.close();
  });

  test('concurrent range requests for the same chunk share one stream',
      () async {
    final pipeliner = VideoStreamPipeliner();
    final telegram = _GatedStreamTelegramService();
    ServiceLocator.instance.setTelegramForTesting(telegram);
    ServiceLocator.instance.setInitializedForTesting(true);
    InFlightChunkRegistry.instance.clearForTesting();
    final record = FileRecord(
      fileId: 'chunk_race_file',
      name: 'video.mp4',
      metadataMessageId: 0,
      metadataFileId: 'meta-id',
      sizeMb: 0.002,
      mimeType: 'video/mp4',
      uploadedAt: DateTime.now(),
      chunkCount: 2,
      sha256Hash: 'dummy',
    );
    final chunkMap = {
      1: ChunkInfo(
        index: 1,
        fileId: 'remote-chunk-1',
        sizeMb: 2048 / 1048576,
        messageId: 5,
      ),
    };
    final output1 = StreamController<List<int>>();
    final output2 = StreamController<List<int>>();
    output1.stream.listen((_) {});
    output2.stream.listen((_) {});
    final futures = <Future<int>>[];

    try {
      futures.add(pipeliner.pipeChunkRange(
        record: record,
        chunkIndex: 0,
        sliceStart: 0,
        sliceEnd: 2048,
        output: output1,
        chunkMap: chunkMap,
      ));
      await telegram.firstStarted.future.timeout(const Duration(seconds: 2));

      futures.add(pipeliner.pipeChunkRange(
        record: record,
        chunkIndex: 0,
        sliceStart: 0,
        sliceEnd: 2048,
        output: output2,
        chunkMap: chunkMap,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        telegram.streamCalls,
        equals(1),
        reason: 'The second request must wait for the in-flight chunk stream',
      );

      telegram.allowFirstStream.complete();
      telegram.firstController.add(Uint8List(2048));
      await telegram.firstController.close();

      final results =
          await Future.wait(futures).timeout(const Duration(seconds: 2));
      expect(results, equals([2048, 2048]));
    } finally {
      if (!telegram.allowFirstStream.isCompleted) {
        telegram.allowFirstStream.complete();
      }
      if (!telegram.firstController.isClosed) {
        await telegram.firstController.close();
      }
      await output1.close();
      await output2.close();
      InFlightChunkRegistry.instance.clearForTesting();
      ServiceLocator.instance.setInitializedForTesting(false);
    }
  });

  test('resolveChunkFileId correctly handles 0-based and 1-based chunk maps',
      () {
    final pipeliner = VideoStreamPipeliner();
    final record = FileRecord(
      fileId: 'rec_id',
      name: 'vid.mkv',
      metadataMessageId: 0,
      sizeMb: 50.0,
      mimeType: 'video/x-matroska',
      uploadedAt: DateTime.now(),
      chunkCount: 2,
      sha256Hash: 'dummy',
    );

    // 0-based map: {0: chunkA, 1: chunkB}
    final zeroBasedMap = {
      0: ChunkInfo(
          index: 0, fileId: 'zero_chunk_0', sizeMb: 25.0, messageId: 1),
      1: ChunkInfo(
          index: 1, fileId: 'zero_chunk_1', sizeMb: 25.0, messageId: 2),
    };

    expect(
      pipeliner.resolveChunkFileIdForTesting(record, 0, zeroBasedMap),
      equals('zero_chunk_0'),
    );
    expect(
      pipeliner.resolveChunkFileIdForTesting(record, 1, zeroBasedMap),
      equals('zero_chunk_1'),
    );

    // 1-based map: {1: chunkA, 2: chunkB}
    final oneBasedMap = {
      1: ChunkInfo(index: 1, fileId: 'one_chunk_1', sizeMb: 25.0, messageId: 1),
      2: ChunkInfo(index: 2, fileId: 'one_chunk_2', sizeMb: 25.0, messageId: 2),
    };

    expect(
      pipeliner.resolveChunkFileIdForTesting(record, 0, oneBasedMap),
      equals('one_chunk_1'),
    );
    expect(
      pipeliner.resolveChunkFileIdForTesting(record, 1, oneBasedMap),
      equals('one_chunk_2'),
    );
  });
}
