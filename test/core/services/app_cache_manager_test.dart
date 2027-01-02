/*
 * File: app_cache_manager_test.dart
 * Description: Unit tests validating AppCacheManager partition stats, limit configuration, and LRU eviction logic.
 */

import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telstorage/core/services/app_cache_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => Directory.systemTemp.path,
    );
  });

  group('AppCacheManager Unit Tests', () {
    test('Singleton instance is consistent', () {
      final m1 = AppCacheManager.instance;
      final m2 = AppCacheManager.instance;
      expect(identical(m1, m2), isTrue);
    });

    test('Loads default cache limit of 250 MB when unset', () async {
      final limit = await AppCacheManager.instance.getCacheLimitMb();
      expect(limit, AppCacheManager.defaultCacheLimitMb);
      expect(limit, 250);
    });

    test('Sets and persists updated user cache limit', () async {
      await AppCacheManager.instance.setCacheLimitMb(500);
      final updated = await AppCacheManager.instance.getCacheLimitMb();
      expect(updated, 500);
    });

    test('CachePartitionStats computes total bytes and formats correctly', () {
      const stats = CachePartitionStats(
        thumbnailBytes: 15 * 1024 * 1024, // 15 MB
        thumbnailCount: 120,
        imageCacheBytes: 8 * 1024 * 1024, // 8 MB
        imageCacheCount: 10,
        documentCacheBytes: 3 * 1024 * 1024, // 3 MB
        documentCacheCount: 2,
        databaseBytes: 5 * 1024 * 1024, // 5 MB
        tempBytes: 2 * 1024 * 1024, // 2 MB
        limitMb: 250,
      );

      expect(stats.totalBytes, 33 * 1024 * 1024);
      expect(stats.totalMb, 33.0);
      expect(stats.formattedThumbnails, '15.0 MB');
      expect(stats.formattedImageCache, '8.0 MB');
      expect(stats.formattedDocumentCache, '3.0 MB');
      expect(stats.formattedDatabase, '5.0 MB');
      expect(stats.formattedTemp, '2.0 MB');
      expect(stats.formattedTotal, '33.0 MB');
    });

    test('Supported limits contains expected steps', () {
      expect(AppCacheManager.supportedLimitsMb,
          containsAll([50, 100, 250, 500, 1024, 2048]));
    });

    test('getPartitionStats counts only app-owned temp files', () async {
      final dir = Directory.systemTemp.createTempSync('app_cache_stats_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => dir.path,
        );
        final owned = File('${dir.path}/telstorage_thumb_stats.jpg')
          ..writeAsStringSync('12345');
        final ownedDir = Directory('${dir.path}/telstorage_zip_stats')
          ..createSync();
        File('${ownedDir.path}/part.bin').writeAsBytesSync(List.filled(7, 1));
        File('${dir.path}/unrelated.tmp').writeAsBytesSync(List.filled(100, 1));

        final stats = await AppCacheManager.instance.getPartitionStats();

        expect(stats.tempBytes, equals(owned.lengthSync() + 7));
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => Directory.systemTemp.path,
        );
      }
    });

    test('enforceCacheLimit evicts oldest video thumbnails', () async {
      final dir = Directory.systemTemp.createTempSync('app_cache_video_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => dir.path,
        );
        final videoDir = Directory('${dir.path}/video_thumbs')..createSync();
        final oldest = File('${videoDir.path}/old.jpg');
        final newest = File('${videoDir.path}/new.jpg');
        for (final file in [oldest, newest]) {
          file.openSync(mode: FileMode.write)
            ..truncateSync(600 * 1024)
            ..closeSync();
          expect(file.lengthSync(), 600 * 1024);
        }
        oldest.setLastModifiedSync(DateTime(2026, 1, 1));
        newest.setLastModifiedSync(DateTime(2026, 6, 1));
        final before = AppCacheManager.instance.cacheChangeNotifier.value;

        await AppCacheManager.instance.enforceCacheLimit(1);

        expect(oldest.existsSync(), isFalse);
        expect(newest.existsSync(), isTrue);
        expect(
          AppCacheManager.instance.cacheChangeNotifier.value,
          equals(before + 1),
        );
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => Directory.systemTemp.path,
        );
      }
    });

    test(
        'enforceCacheLimit budgets video chunks against other cache partitions',
        () async {
      final dir = Directory.systemTemp.createTempSync('app_cache_video_limit_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => dir.path,
        );
        final chunkDir = Directory('${dir.path}/video_chunks/vid_1')
          ..createSync(recursive: true);
        final chunk = File('${chunkDir.path}/chunk_0.part')
          ..writeAsBytesSync(List.filled(700 * 1024, 1));
        File('${dir.path}/app.hive')
            .writeAsBytesSync(List.filled(500 * 1024, 1));
        final before = AppCacheManager.instance.cacheChangeNotifier.value;

        await AppCacheManager.instance.enforceCacheLimit(1);

        expect(chunk.existsSync(), isFalse);
        final stats = await AppCacheManager.instance.getPartitionStats();
        expect(stats.totalBytes, lessThanOrEqualTo(1024 * 1024));
        expect(
          AppCacheManager.instance.cacheChangeNotifier.value,
          equals(before + 1),
        );
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => Directory.systemTemp.path,
        );
      }
    });

    test('clearThumbnailCache and clearTempCache notify cache listeners',
        () async {
      final dir = Directory.systemTemp.createTempSync('app_cache_notify_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => dir.path,
        );
        final thumbDir = Directory('${dir.path}/thumbnails')..createSync();
        final videoThumbDir = Directory('${dir.path}/video_thumbs')
          ..createSync();
        File('${thumbDir.path}/thumb.jpg').writeAsStringSync('thumb');
        File('${videoThumbDir.path}/video.jpg').writeAsStringSync('thumb');
        final ownedTemp = File('${dir.path}/telstorage_cached_tmp.bin')
          ..writeAsStringSync('tmp');
        final before = AppCacheManager.instance.cacheChangeNotifier.value;

        await AppCacheManager.instance.clearThumbnailCache();
        expect(thumbDir.existsSync(), isFalse);
        expect(videoThumbDir.existsSync(), isFalse);
        expect(
          AppCacheManager.instance.cacheChangeNotifier.value,
          equals(before + 1),
        );

        await AppCacheManager.instance.clearTempCache();
        expect(ownedTemp.existsSync(), isFalse);
        expect(
          AppCacheManager.instance.cacheChangeNotifier.value,
          equals(before + 2),
        );
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => Directory.systemTemp.path,
        );
      }
    });

    test('clearTempCache removes only app-owned temp entries', () async {
      final dir = Directory.systemTemp.createTempSync('app_cache_clear_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => dir.path,
        );
        final ownedFile = File('${dir.path}/telstorage_thumb_x.jpg')
          ..writeAsStringSync('x');
        final ownedDir = Directory('${dir.path}/telstorage_web_share_zip_abc')
          ..createSync();
        final foreignFile = File('${dir.path}/other_app.tmp')
          ..writeAsStringSync('keep');
        final genericForeign = [
          File('${dir.path}/sub_123.srt')..writeAsStringSync('keep'),
          File('${dir.path}/qr_123.png')..writeAsStringSync('keep'),
          File('${dir.path}/temp_thumb_x.jpg')..writeAsStringSync('keep'),
        ];

        await AppCacheManager.instance.clearTempCache();

        expect(ownedFile.existsSync(), isFalse);
        expect(ownedDir.existsSync(), isFalse);
        expect(foreignFile.existsSync(), isTrue);
        for (final file in genericForeign) {
          expect(file.existsSync(), isTrue,
              reason: '${file.path} is not owned by TelStorage');
        }
      } finally {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => Directory.systemTemp.path,
        );
      }
    });
  });
}
