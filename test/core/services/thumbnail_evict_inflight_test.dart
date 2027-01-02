/*
 * File: thumbnail_evict_inflight_test.dart
 * Description: Regression tests ensuring deleted thumbnails are not re-cached by in-flight downloads.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';

class _GatedTelegram extends Fake implements TelegramService {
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
  late _GatedTelegram telegram;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('thumb_evict_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    telegram = _GatedTelegram();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('evict during in-flight download prevents memory and disk re-cache',
      () async {
    final repo = ThumbnailRepository(telegram);
    final file = FileRecord(
      fileId: 'evicted-thumb',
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

    final resultFuture = repo.getThumbnailData(file);
    for (var i = 0; i < 20 && telegram.requestedFileIds.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(telegram.requestedFileIds, contains('thumb-file-id'));

    await repo.evict(file.fileId);
    telegram.gate.complete(Uint8List.fromList([1, 2, 3]));
    expect(await resultFuture, isNull);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(repo.memoryCacheCount, 0);
    expect(
      File('${tempDir.path}/thumbnails/${file.fileId}.jpg').existsSync(),
      isFalse,
      reason: 'evicted thumbnail must not be re-created on disk',
    );
  });
}
