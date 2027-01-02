/*
 * File: web_share_nourl_requeue_test.dart
 * Description: Regression test ensuring completed share records without a public URL are re-enqueued instead of blocking re-sharing.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _NoopDownloadService implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord file,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    throw StateError('download should not be called while offline');
  }

  @override
  Future<SaveResult> saveAndOpen(
    Uint8List bytes,
    String filename, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async =>
      const SaveResult(success: false, message: 'unused');

  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async =>
      const SaveResult(success: false, message: 'unused');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('web_share_nourl_requeue_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    Connectivity.mockConnectionStatus = null;
    TransferQueueService.instance.clearAll();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('completed share missing URL is re-enqueued instead of skipped',
      () async {
    final boxName =
        'test_web_share_nourl_${DateTime.now().millisecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    Connectivity.mockConnectionStatus = true;

    try {
      final orphaned = WebShareJob(
        fileId: 'nourl_share',
        name: 'orphan.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        status: 'completed',
        progress: 1.0,
        completedAt: DateTime.now(),
        addedAt: DateTime.now(),
      );
      await box.put(orphaned.fileId, orphaned.toMap());
      Connectivity.mockConnectionStatus = false;

      final service = WebShareQueueService(_NoopDownloadService(), boxName);
      final file = FileRecord(
        fileId: orphaned.fileId,
        name: orphaned.name,
        mimeType: orphaned.mimeType,
        sizeMb: orphaned.sizeMb,
        metadataMessageId: 1,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      await service.enqueueShare(file);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final stored = WebShareJob.fromMap(
        Map<dynamic, dynamic>.from(box.get(orphaned.fileId) as Map),
      );
      expect(stored.status, isNot(equals('completed')));
      expect(
          TransferQueueService.instance.tasks.any((t) => t.id == file.fileId),
          isTrue);
    } finally {
      await box.close();
    }
  });
}
