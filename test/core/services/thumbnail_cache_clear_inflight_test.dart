/*
 * File: thumbnail_cache_clear_inflight_test.dart
 * Description: Regression test ensuring clearing thumbnail cache clears memory and prevents in-flight downloads from repopulating memory or disk.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/app_cache_manager.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';

class _GatedThumbnailTelegram extends Fake implements TelegramService {
  final Completer<Uint8List> gate = Completer<Uint8List>();
  final List<String> requestedFileIds = [];

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) {
    requestedFileIds.add(fileId);
    return gate.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _GatedThumbnailTelegram telegram;
  late ThumbnailRepository repository;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('thumb_cache_clear_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    telegram = _GatedThumbnailTelegram();
    repository = ThumbnailRepository(telegram);
    ServiceLocator.instance.setThumbnailRepositoryForTesting(repository);
    ServiceLocator.instance.setInitializedForTesting(true);
  });

  tearDown(() {
    ServiceLocator.instance.setInitializedForTesting(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('clearThumbnailCache clears memory and blocks in-flight repopulation',
      () async {
    repository.addToMemoryCache('cached_id', Uint8List.fromList([1, 2, 3]));
    final file = FileRecord(
      fileId: 'inflight-thumb',
      name: 'photo.jpg',
      mimeType: 'image/jpeg',
      sizeMb: 0.1,
      metadataMessageId: 1,
      metadataFileId: 'meta',
      thumbnailFileId: 'thumb-file-id',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    final resultFuture = repository.getThumbnailData(file);
    for (var i = 0; i < 20 && telegram.requestedFileIds.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(telegram.requestedFileIds, contains('thumb-file-id'));

    await AppCacheManager.instance.clearThumbnailCache();
    expect(repository.memoryCacheCount, equals(0));
    expect(await resultFuture, isNull);

    telegram.gate.complete(Uint8List.fromList([9, 8, 7]));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(repository.memoryCacheCount, equals(0));
    expect(
      File('${tempDir.path}/thumbnails/${file.fileId}.jpg').existsSync(),
      isFalse,
      reason: 'cleared in-flight thumbnail must not recreate disk cache',
    );
  });
}
