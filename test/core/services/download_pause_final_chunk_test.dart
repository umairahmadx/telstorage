/*
 * File: download_pause_final_chunk_test.dart
 * Description: Regression tests verifying pausing during the final downloaded chunk holds completion until resume for in-memory and streamed-to-disk paths.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';

class _PausingTelegram extends TelegramService {
  final Map<String, Uint8List> files = {};
  String? pauseWhenDownloading;
  String? fileIdToPause;

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    final bytes = files[fileId];
    if (bytes == null) throw Exception('File not found: $fileId');
    if (fileId == pauseWhenDownloading && fileIdToPause != null) {
      TransferQueueService.instance.pauseTask(fileIdToPause!);
    }
    return bytes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('download_pause_test_');
    ServiceLocator.instance.setInitializedForTesting(false);
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  FileRecord makeRecord(String id, Uint8List payload) {
    final hash = sha256.convert(payload).toString();
    return FileRecord(
      fileId: id,
      name: 'paused.bin',
      metadataMessageId: 1,
      metadataFileId: 'meta_$id',
      sizeMb: payload.length / (1024 * 1024),
      mimeType: 'application/octet-stream',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: hash,
    );
  }

  Uint8List metadataFor(FileRecord record, String partId) {
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'file_id': record.fileId,
      'name': record.name,
      'size_mb': record.sizeMb,
      'chunk_count': 1,
      'sha256': record.sha256Hash,
      'chunks': [
        {
          'index': 1,
          'message_id': 1,
          'file_id': partId,
          'size_mb': record.sizeMb,
          'part_name': record.name,
        }
      ],
    })));
  }

  test('pause during final in-memory chunk waits until resume', () async {
    final payload = Uint8List.fromList(List.generate(1024, (i) => i % 256));
    final record = makeRecord('pause_mem', payload);
    final telegram = _PausingTelegram()
      ..files['meta_pause_mem'] = metadataFor(record, 'part_mem')
      ..files['part_mem'] = payload
      ..pauseWhenDownloading = 'part_mem'
      ..fileIdToPause = record.fileId;
    ServiceLocator.instance.setDownloadServiceForTesting(
      DownloadService(telegram),
    );
    TransferQueueService.instance.addTask(TransferTask(
      id: record.fileId,
      name: record.name,
      type: TransferType.download,
      sizeMb: record.sizeMb,
      addedAt: DateTime.now(),
      status: TransferStatus.downloading,
    ));
    var completed = false;
    final future = DownloadService(telegram)
        .downloadFile(record, (_, __) {})
        .whenComplete(() => completed = true);

    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(completed, isFalse);
    expect(TransferQueueService.instance.isPaused(record.fileId), isTrue);

    TransferQueueService.instance.resumeTask(record.fileId);
    final bytes = await future.timeout(const Duration(seconds: 4));
    expect(bytes, equals(payload));
    expect(completed, isTrue);
  });

  test('pause during final streamed chunk waits before finalizing file',
      () async {
    final payload = Uint8List.fromList(List.generate(1024, (i) => 255 - i));
    final record = makeRecord('pause_disk', payload);
    final telegram = _PausingTelegram()
      ..files['meta_pause_disk'] = metadataFor(record, 'part_disk')
      ..files['part_disk'] = payload
      ..pauseWhenDownloading = 'part_disk'
      ..fileIdToPause = record.fileId;
    TransferQueueService.instance.addTask(TransferTask(
      id: record.fileId,
      name: record.name,
      type: TransferType.download,
      sizeMb: record.sizeMb,
      addedAt: DateTime.now(),
      status: TransferStatus.downloading,
    ));
    final target = '${tempDir.path}/final.bin';
    var completed = false;
    final future = DownloadService(telegram)
        .downloadFileToDisk(record, (_, __) {}, explicitTargetPath: target)
        .whenComplete(() => completed = true);

    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(completed, isFalse);
    expect(File(target).existsSync(), isFalse);

    TransferQueueService.instance.resumeTask(record.fileId);
    final result = await future.timeout(const Duration(seconds: 4));
    expect(result.success, isTrue);
    expect(File(target).readAsBytesSync(), equals(payload));
    expect(completed, isTrue);
  });
}
