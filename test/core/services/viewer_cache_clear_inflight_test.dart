/*
 * File: viewer_cache_clear_inflight_test.dart
 * Description: Regression test ensuring clearing image/document caches invalidates in-flight writes and prevents disk repopulation.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/app_cache_manager.dart';
import 'package:telstorage/core/services/document_viewer_cache_service.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';

class _QueuedGatedDownloadService extends Fake implements DownloadService {
  final Map<String, Completer<Uint8List>> gates = {};
  final List<String> started = [];

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    started.add(record.fileId);
    onProgress(0.5, 'Downloading');
    return gates.putIfAbsent(record.fileId, Completer<Uint8List>.new).future;
  }
}

FileRecord _record(String id, String name, String mime) => FileRecord(
      fileId: id,
      name: name,
      metadataMessageId: 1,
      sizeMb: 0.5,
      mimeType: mime,
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash_$id',
    );

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 50; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Condition was not met');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _QueuedGatedDownloadService downloadService;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('viewer_cache_clear_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    downloadService = _QueuedGatedDownloadService();
    ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
    ServiceLocator.instance.setInitializedForTesting(true);
  });

  tearDown(() {
    for (final gate in downloadService.gates.values) {
      if (!gate.isCompleted) gate.complete(Uint8List.fromList([1]));
    }
    ServiceLocator.instance.setInitializedForTesting(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('clearImageCache blocks in-flight image repopulating disk', () async {
    final file = _record('inflight_image', 'photo.jpg', 'image/jpeg');
    final service = ImageViewerCacheService.instance;

    final future = service.downloadImageToCache(file);
    await _waitUntil(() => downloadService.started.contains(file.fileId));

    await AppCacheManager.instance.clearImageCache();
    downloadService.gates[file.fileId]!.complete(Uint8List.fromList([1, 2, 3]));
    expect(await future, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final target = await service.getCacheTargetFile(file);
    expect(target.existsSync(), isFalse);
  });

  test('clearDocumentCache blocks in-flight document repopulating disk',
      () async {
    final file = _record('inflight_doc', 'manual.pdf', 'application/pdf');
    final service = DocumentViewerCacheService.instance;

    final future = service.getOrDownloadFile(file);
    await _waitUntil(() => downloadService.started.contains(file.fileId));

    await AppCacheManager.instance.clearDocumentCache();
    downloadService.gates[file.fileId]!.complete(Uint8List.fromList([4, 5, 6]));
    expect(await future, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final target = await service.getCacheTargetFile(file);
    expect(target.existsSync(), isFalse);
  });
}
