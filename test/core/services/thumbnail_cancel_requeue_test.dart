/*
 * File: thumbnail_cancel_requeue_test.dart
 * Description: Regression test ensuring a cancelled in-flight thumbnail request cannot clear the deduplication entry of a newer request for the same file.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';

class _SequencedTelegram extends Fake implements TelegramService {
  final List<Completer<Uint8List>> gates = [];
  final List<String> requestedFileIds = [];

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) {
    requestedFileIds.add(fileId);
    final gate = Completer<Uint8List>();
    gates.add(gate);
    return gate.future;
  }
}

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
  late _SequencedTelegram telegram;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('thumb_cancel_requeue_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    telegram = _SequencedTelegram();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('cancelled request finishing preserves deduplication for new request',
      () async {
    final repo = ThumbnailRepository(telegram);
    final file = FileRecord(
      fileId: 'requeued-thumb',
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

    final firstFuture = repo.getThumbnailData(file);
    await _waitUntil(() => telegram.requestedFileIds.length == 1);

    repo.cancelThumbnailRequest(file.fileId);
    expect(await firstFuture, isNull);

    final secondFuture = repo.getThumbnailData(file);
    final thirdFuture = repo.getThumbnailData(file);
    expect(thirdFuture, same(secondFuture));

    telegram.gates[0].completeError(Exception('offline'));
    await _waitUntil(() => telegram.requestedFileIds.length == 2);

    final fourthFuture = repo.getThumbnailData(file);
    expect(
      fourthFuture,
      same(secondFuture),
      reason: 'newer request must remain deduplicated after old request exits',
    );

    final bytes = Uint8List.fromList([9, 8, 7]);
    telegram.gates[1].complete(bytes);
    expect(await secondFuture, equals(bytes));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(telegram.requestedFileIds.length, equals(2));
  });
}
