/*
 * File: video_chunk_cache_manager_test.dart
 * Description: Unit tests for VideoChunkCacheManager verifying chunk storage, atomic write, LRU touch updates, cache size calculation, and eviction.
 */

import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:telstorage/core/services/video_chunk_cache_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late VideoChunkCacheManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('video_chunk_cache_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    manager = VideoChunkCacheManager.instance;
    manager.setBaseDirForTesting(tempDir);
  });

  tearDown(() async {
    manager.setBaseDirForTesting(null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('VideoChunkCacheManager Unit Tests', () {
    test('TC-VCM-01: saves chunk atomically and returns cached chunk file',
        () async {
      const fileId = 'vid_test_1';
      const chunkIndex = 0;
      final data = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

      // Initially null
      final before = await manager.getCachedChunk(fileId, chunkIndex);
      expect(before, isNull);

      // Save chunk
      final savedFile = await manager.saveChunk(fileId, chunkIndex, data);
      expect(savedFile.existsSync(), isTrue);
      expect(savedFile.path.endsWith('chunk_0.part'), isTrue);
      expect(await savedFile.readAsBytes(), equals(data));

      // Now cached
      final cached = await manager.getCachedChunk(fileId, chunkIndex);
      expect(cached, isNotNull);
      expect(cached!.existsSync(), isTrue);
      expect(await cached.readAsBytes(), equals(data));
    });

    test('TC-VCM-02: calculates total cache bytes across chunks and files',
        () async {
      final data1 = Uint8List(100);
      final data2 = Uint8List(250);

      await manager.saveChunk('vid_a', 0, data1);
      await manager.saveChunk('vid_a', 1, data2);
      await manager.saveChunk('vid_b', 0, data1);

      final totalBytes = await manager.getTotalVideoCacheBytes();
      expect(totalBytes, equals(100 + 250 + 100));
    });

    test('TC-VCM-06: failed chunk promotion removes staging temp file',
        () async {
      const fileId = 'vid_blocked';
      final dir = await manager.getChunkDir(fileId);
      await Directory(p.join(dir.path, 'chunk_0.part')).create();

      await expectLater(
        manager.saveChunk(fileId, 0, Uint8List.fromList([1, 2, 3])),
        throwsA(isA<FileSystemException>()),
      );

      final tempLeftovers = dir
          .listSync()
          .whereType<File>()
          .where((entry) => entry.path.endsWith('.tmp'))
          .toList();
      expect(
        tempLeftovers,
        isEmpty,
        reason: 'failed chunk writes must not leave .tmp staging files',
      );
    });

    test('TC-VCM-03: clears specific file chunks or all video cache', () async {
      await manager.saveChunk('vid_1', 0, Uint8List(50));
      await manager.saveChunk('vid_2', 0, Uint8List(50));

      // Clear only vid_1
      await manager.clearVideoCache(fileId: 'vid_1');
      expect(await manager.getCachedChunk('vid_1', 0), isNull);
      expect(await manager.getCachedChunk('vid_2', 0), isNotNull);

      // Clear all
      await manager.clearVideoCache();
      expect(await manager.getCachedChunk('vid_2', 0), isNull);
      expect(await manager.getTotalVideoCacheBytes(), equals(0));
    });

    test('TC-VCM-04: evicts oldest chunks when exceeding maxSizeBytes',
        () async {
      final chunk1 = Uint8List(100);
      final chunk2 = Uint8List(100);
      final chunk3 = Uint8List(100);

      final file1 = await manager.saveChunk('vid_lru', 0, chunk1);
      // Ensure file1 has an older timestamp
      file1.setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 5)));

      final file2 = await manager.saveChunk('vid_lru', 1, chunk2);
      file2.setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 2)));

      await manager.saveChunk('vid_lru', 2, chunk3);

      expect(await manager.getTotalVideoCacheBytes(), equals(300));

      // Evict with 150-byte ceiling (should delete chunk 0 and chunk 1)
      await manager.evictOldestIfNeeded(maxSizeBytes: 150);

      expect(await manager.getCachedChunk('vid_lru', 0), isNull);
      expect(await manager.getTotalVideoCacheBytes(), lessThanOrEqualTo(150));
    });

    test(
        'TC-VCM-05: two-tier eviction deletes other videos chunks before active video chunks',
        () async {
      // Create 2 chunks for old/inactive video (100 bytes each)
      final oldChunk0 =
          await manager.saveChunk('vid_inactive', 0, Uint8List(100));
      final oldChunk1 =
          await manager.saveChunk('vid_inactive', 1, Uint8List(100));

      // Create 2 chunks for actively streaming video (100 bytes each)
      final activeChunk0 =
          await manager.saveChunk('vid_active', 0, Uint8List(100));
      final activeChunk1 =
          await manager.saveChunk('vid_active', 1, Uint8List(100));

      // Make activeChunk0 older than oldChunk1 to verify tier priority takes precedence over pure timestamp
      activeChunk0.setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 2)));
      oldChunk0.setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 1)));
      oldChunk1.setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 30)));
      activeChunk1.setLastModifiedSync(DateTime.now());

      expect(await manager.getTotalVideoCacheBytes(), equals(400));

      // Evict with 250-byte ceiling, specifying activeFileId = 'vid_active'
      // 400 - 250 = 150 bytes need to be freed.
      // Since vid_inactive has 200 bytes across its 2 chunks, BOTH vid_inactive chunks must be evicted FIRST,
      // leaving active video chunks untouched (even though activeChunk0 has an older timestamp!).
      await manager.evictOldestIfNeeded(
          maxSizeBytes: 250, activeFileId: 'vid_active');

      expect(await manager.getCachedChunk('vid_inactive', 0), isNull);
      expect(await manager.getCachedChunk('vid_inactive', 1), isNull);
      expect(await manager.getCachedChunk('vid_active', 0), isNotNull);
      expect(await manager.getCachedChunk('vid_active', 1), isNotNull);
      expect(await manager.getTotalVideoCacheBytes(), equals(200));
    });

    test(
        'TC-VCM-06: getCachedChunkIndices returns indices and saveChunk notifies chunkChangeNotifier',
        () async {
      const fileId = 'vid_indices_test';
      var notificationCount = 0;
      manager.chunkChangeNotifier.addListener(() {
        notificationCount++;
      });

      // Initially empty
      final initialIndices = await manager.getCachedChunkIndices(fileId);
      expect(initialIndices, isEmpty);

      // Save chunk 0 and chunk 2
      await manager.saveChunk(fileId, 0, Uint8List(50));
      await manager.saveChunk(fileId, 2, Uint8List(50));

      expect(notificationCount, equals(2));

      final cachedIndices = await manager.getCachedChunkIndices(fileId);
      expect(cachedIndices, equals({0, 2}));
    });

    test('TC-VCM-08: zero-byte cached chunk is discarded and replaced',
        () async {
      const fileId = 'vid_zero_chunk';
      final dir = await manager.getChunkDir(fileId);
      final zeroChunk = File(p.join(dir.path, 'chunk_0.part'));
      await zeroChunk.writeAsBytes(const []);
      final zeroChunk1 = File(p.join(dir.path, 'chunk_1.part'));
      await zeroChunk1.writeAsBytes(const []);

      expect(await manager.getCachedChunk(fileId, 0), isNull);
      expect(zeroChunk.existsSync(), isFalse);
      expect(await manager.getCachedChunkIndices(fileId), isEmpty);

      final data = Uint8List.fromList([1, 2, 3, 4]);
      final saved = await manager.saveChunk(fileId, 0, data);
      expect(await saved.readAsBytes(), equals(data));

      await zeroChunk.writeAsBytes(const []);
      expect(await manager.getCachedChunkIndices(fileId), isEmpty);
      final replaced = await manager.saveChunk(fileId, 0, data);
      expect(await replaced.readAsBytes(), equals(data));
      expect(await manager.getCachedChunkIndices(fileId), equals({0}));
    });

    test('TC-VCM-07: sanitizes traversal and Windows reserved fileIds safely',
        () async {
      expect(VideoChunkCacheManager.sanitizeFileId('.'), equals('unknown'));
      expect(VideoChunkCacheManager.sanitizeFileId('..'), equals('unknown'));
      expect(VideoChunkCacheManager.sanitizeFileId('CON'), equals('file_CON'));
      expect(
        VideoChunkCacheManager.sanitizeFileId('com1.part'),
        equals('file_com1.part'),
      );
      expect(
        VideoChunkCacheManager.sanitizeFileId('..\\..\\etc'),
        isNot(contains('..')),
      );

      final saved = await manager.saveChunk('..', 0, Uint8List(8));
      final base = await manager.getBaseDir();
      expect(p.isWithin(base.path, saved.path), isTrue);
      expect(saved.parent.path, equals(p.join(base.path, 'unknown')));
      expect(saved.path.endsWith('chunk_0.part'), isTrue);
    });
  });
}
