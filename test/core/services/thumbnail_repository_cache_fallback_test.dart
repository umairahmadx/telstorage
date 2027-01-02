/*
 * File: thumbnail_repository_cache_fallback_test.dart
 * Description: Regression tests ensuring stale or unreadable disk thumbnails fall back to a fresh download.
 */

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';

class _CountingTelegram extends Fake implements TelegramService {
  int downloadCalls = 0;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    downloadCalls++;
    return Uint8List.fromList([1, 2, 3, 4]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('unreadable cached thumbnail falls back to a network download',
      () async {
    if (Platform.isWindows) return;
    final tempDir =
        Directory.systemTemp.createTempSync('thumb_cache_fallback_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tempDir.path);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final thumbnails = Directory('${tempDir.path}/thumbnails')
      ..createSync(recursive: true);
    final cachedFile = File('${thumbnails.path}/bad_thumb.jpg')
      ..writeAsBytesSync([9]);
    await Process.run('chmod', ['000', cachedFile.path]);
    addTearDown(() async {
      if (cachedFile.existsSync()) {
        await Process.run('chmod', ['644', cachedFile.path]);
      }
    });

    final telegram = _CountingTelegram();
    final repository = ThumbnailRepository(telegram);
    final file = FileRecord(
      fileId: 'bad_thumb',
      name: 'photo.jpg',
      metadataMessageId: 1,
      sizeMb: 0.1,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash_bad_thumb',
      thumbnailFileId: 'bad_thumb_telegram',
    );

    final result = await repository.getThumbnailData(file);

    expect(result, isA<Uint8List>());
    expect(result, equals(Uint8List.fromList([1, 2, 3, 4])));
    expect(
      telegram.downloadCalls,
      equals(1),
      reason: 'an unreadable disk cache must be replaced from the network',
    );
  });
}
