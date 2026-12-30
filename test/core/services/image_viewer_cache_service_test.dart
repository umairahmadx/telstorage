/*
 * File: image_viewer_cache_service_test.dart
 * Description: Unit tests verifying image identification, cache target path resolution, and LRU touch timestamp updates.
 */

import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/app_cache_manager.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';

class _GatedDownloadService extends Fake implements DownloadService {
  final Completer<Uint8List> gate = Completer<Uint8List>();
  final List<String> started = [];

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    started.add(record.fileId);
    onProgress(0.5, 'Downloading');
    return await gate.future;
  }
}

class _BytesDownloadService extends Fake implements DownloadService {
  final Uint8List bytes;
  final List<String> started = [];

  _BytesDownloadService(this.bytes);

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    started.add(record.fileId);
    onProgress(1.0, 'Done');
    return bytes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('image_viewer_cache_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ImageViewerCacheService Unit Tests', () {
    test('TC-01: isImageRecord validates image MIME types and extensions', () {
      final imgJpg = FileRecord(
        fileId: 'img1',
        name: 'photo.jpg',
        metadataMessageId: 1,
        sizeMb: 1.2,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash1',
      );

      final imgPngNoMime = FileRecord(
        fileId: 'img2',
        name: 'screenshot.PNG',
        metadataMessageId: 2,
        sizeMb: 2.0,
        mimeType: '',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash2',
      );

      final pdfDoc = FileRecord(
        fileId: 'doc1',
        name: 'manual.pdf',
        metadataMessageId: 3,
        sizeMb: 3.5,
        mimeType: 'application/pdf',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash3',
      );

      final videoFile = FileRecord(
        fileId: 'vid1',
        name: 'video.mp4',
        metadataMessageId: 4,
        sizeMb: 10.0,
        mimeType: 'video/mp4',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash4',
      );

      expect(ImageViewerCacheService.isImageRecord(imgJpg), isTrue);
      expect(ImageViewerCacheService.isImageRecord(imgPngNoMime), isTrue);
      expect(ImageViewerCacheService.isImageRecord(pdfDoc), isFalse);
      expect(ImageViewerCacheService.isImageRecord(videoFile), isFalse);
    });

    test('TC-02: getCacheTargetFile resolves path under image_cache partition',
        () async {
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'test_file_123',
        name: 'vacation.webp',
        metadataMessageId: 10,
        sizeMb: 1.5,
        mimeType: 'image/webp',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      final targetFile = await service.getCacheTargetFile(file);
      expect(targetFile.path, contains('image_cache'));
      expect(targetFile.path, endsWith('test_file_123.webp'));
      expect(targetFile.parent.existsSync(), isTrue);
    });

    test(
        'TC-03: getCachedImageFile touches lastModified timestamp on cache hit (LRU Touch)',
        () async {
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'lru_file_456',
        name: 'landscape.jpg',
        metadataMessageId: 11,
        sizeMb: 2.1,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      // Initially not cached
      final initialCheck = await service.getCachedImageFile(file);
      expect(initialCheck, isNull);

      // Create simulated cached file with older timestamp
      final targetFile = await service.getCacheTargetFile(file);
      final pastTime = DateTime.now().subtract(const Duration(hours: 2));
      await targetFile.writeAsBytes([1, 2, 3, 4], flush: true);
      targetFile.setLastModifiedSync(pastTime);

      expect(
          targetFile
              .lastModifiedSync()
              .isBefore(DateTime.now().subtract(const Duration(minutes: 90))),
          isTrue);

      // Now query getCachedImageFile
      final hitFile = await service.getCachedImageFile(file);
      expect(hitFile, isNotNull);
      expect(hitFile!.existsSync(), isTrue);

      // Verify that LRU touch refreshed the lastModified to near now
      final touchedTime = hitFile.lastModifiedSync();
      expect(touchedTime.difference(pastTime).inMinutes, greaterThan(60));
    });

    test('TC-04: evict during in-flight download prevents disk re-cache',
        () async {
      final downloadService = _GatedDownloadService();
      ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'evict_inflight_image',
        name: 'photo.jpg',
        metadataMessageId: 12,
        sizeMb: 0.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      final future = service.downloadImageToCache(file);
      for (var i = 0; i < 20 && downloadService.started.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(downloadService.started, contains(file.fileId));

      await service.evict(file.fileId);
      downloadService.gate.complete(Uint8List.fromList([1, 2, 3]));
      expect(await future, isNull);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final target = await service.getCacheTargetFile(file);
      expect(
        target.existsSync(),
        isFalse,
        reason: 'evicted image must not be re-written by in-flight download',
      );
    });

    test('TC-05: getCacheTargetFile sanitizes traversal and reserved ids',
        () async {
      final service = ImageViewerCacheService.instance;
      final traversal = FileRecord(
        fileId: '..',
        name: 'photo.jpg',
        metadataMessageId: 13,
        sizeMb: 0.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      final target = await service.getCacheTargetFile(traversal);
      expect(target.parent.path, endsWith('image_cache'));
      expect(target.uri.pathSegments.last, equals('unknown.jpg'));
      await target.writeAsBytes([1, 2], flush: true);
      await service.evict('..');
      expect(target.existsSync(), isFalse);

      final reserved = FileRecord(
        fileId: 'NUL',
        name: 'image.png',
        metadataMessageId: 14,
        sizeMb: 0.5,
        mimeType: 'image/png',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final reservedTarget = await service.getCacheTargetFile(reserved);
      expect(reservedTarget.uri.pathSegments.last, equals('file_NUL.png'));
    });

    test('TC-06: native share downloads full image instead of thumbnail',
        () async {
      final fullBytes = Uint8List.fromList([9, 8, 7, 6]);
      final downloadService = _BytesDownloadService(fullBytes);
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'share_full_res_image',
        name: 'full_res.jpg',
        metadataMessageId: 15,
        sizeMb: 0.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash_share',
      );

      final thumbFile = File('${tempDir.path}/thumbnails/${file.fileId}.jpg');
      await thumbFile.parent.create(recursive: true);
      await thumbFile.writeAsBytes([1, 2, 3], flush: true);

      var cacheMisses = 0;
      final resolved = await service.resolveNativeShareFile(
        file,
        onCacheMiss: () => cacheMisses++,
      );

      expect(cacheMisses, 1);
      expect(downloadService.started, contains(file.fileId));
      expect(resolved, isNotNull);
      expect(resolved!.path, isNot(thumbFile.path));
      expect(await resolved.readAsBytes(), fullBytes);
    });

    test('caching a full image notifies cache listeners', () async {
      final downloadService = _BytesDownloadService(Uint8List.fromList([9, 8]));
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'notify_full_res_image',
        name: 'notify.jpg',
        metadataMessageId: 16,
        sizeMb: 0.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash_notify',
      );
      final before = AppCacheManager.instance.cacheChangeNotifier.value;

      final cached = await service.downloadImageToCache(file);

      expect(cached, isNotNull);
      expect(cached!.existsSync(), isTrue);
      expect(
        AppCacheManager.instance.cacheChangeNotifier.value,
        greaterThan(before),
      );
    });

    test('downloading an image larger than cache limit keeps it for viewing',
        () async {
      SharedPreferences.setMockInitialValues({'app_cache_limit_mb': 1});
      addTearDown(() => SharedPreferences.setMockInitialValues({}));
      final largeBytes = Uint8List(1536 * 1024);
      largeBytes[0] = 0xFF;
      largeBytes[1] = 0xD8;
      largeBytes[2] = 0xFF;
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(
        _BytesDownloadService(largeBytes),
      );
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'over_limit_image',
        name: 'large.jpg',
        metadataMessageId: 18,
        sizeMb: 1.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash_large',
      );

      final cached = await service.downloadImageToCache(file);

      expect(cached, isNotNull);
      expect(
        cached!.existsSync(),
        isTrue,
        reason: 'the active image must not be evicted before display',
      );
      expect(cached.lengthSync(), equals(largeBytes.length));
    });

    test('failed image cache promotion cleans up its staging file', () async {
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(
        _BytesDownloadService(Uint8List.fromList([1, 2, 3])),
      );
      final service = ImageViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'blocked_image_target',
        name: 'blocked.jpg',
        metadataMessageId: 17,
        sizeMb: 0.5,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash_blocked',
      );
      final target = await service.getCacheTargetFile(file);
      await Directory(target.path).create(recursive: true);

      final cached = await service.downloadImageToCache(file);

      expect(cached, isNull);
      final stagingLeftovers = target.parent
          .listSync()
          .whereType<File>()
          .where((entry) => entry.path.contains('.tmp'))
          .toList();
      expect(
        stagingLeftovers,
        isEmpty,
        reason: 'failed cache writes must not leave .tmp staging files',
      );
    });
  });
}
