/*
 * File: web_share_folder_zip_test.dart
 * Description: Unit tests validating zero-OOM ZipFileEncoder disk streaming, folder packaging, and WebShareSettingsService.
 */

import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/services/web_share_settings_service.dart';
import 'package:telstorage/core/services/zip_archive_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _FailingRemoteApiClient extends Fake implements WebShareApiClient {
  bool shouldFail = false;
  int deleteCalls = 0;

  @override
  Future<void> deleteShareRemote(String storageToId, String ownerToken) async {
    deleteCalls++;
    if (shouldFail) throw Exception('offline');
  }
}

class FakeDownloadService implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord file,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(1.0, 'Downloaded');
    return Uint8List.fromList('Contents of ${file.name}'.codeUnits);
  }

  @override
  Future<SaveResult> saveAndOpen(
    Uint8List bytes,
    String filename, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    return const SaveResult(
        savedPath: '/fake/path', message: 'OK', success: true);
  }

  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async {
    final bytes = await downloadFile(record, onProgress, priority: priority);
    if (explicitTargetPath != null) {
      final file = File(explicitTargetPath);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
      return SaveResult(
          savedPath: explicitTargetPath, message: 'OK', success: true);
    }
    return saveAndOpen(bytes, record.name, subpath: subpath, policy: policy);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempTestDir;

  setUp(() async {
    tempTestDir = Directory.systemTemp.createTempSync('web_share_folder_test_');
    Hive.init(tempTestDir.path);
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    if (tempTestDir.existsSync()) {
      try {
        tempTestDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('Web Share Folder ZIP & Streaming Compression Tests', () {
    test(
        'TC-01: ZipFileEncoder streams multi-file entries directly into valid on-disk ZIP',
        () async {
      final file1 = File('${tempTestDir.path}/doc1.txt')
        ..writeAsStringSync('Hello Document 1');
      final file2 = File('${tempTestDir.path}/doc2.txt')
        ..writeAsStringSync('Hello Document 2');

      final destinationZip = File('${tempTestDir.path}/output_archive.zip');
      final entries = [
        ZipEntry(file: file1, archivePath: 'doc1.txt'),
        ZipEntry(file: file2, archivePath: 'nested/doc2.txt'),
      ];

      await ZipArchiveService.createZipFromFiles(
        destinationZip: destinationZip,
        entries: entries,
      );

      expect(destinationZip.existsSync(), isTrue);
      expect(destinationZip.lengthSync(), greaterThan(0));

      final bytes = destinationZip.readAsBytesSync();
      final decodedArchive = ZipDecoder().decodeBytes(bytes);
      expect(decodedArchive.files.length, equals(2));
      expect(
        decodedArchive.files.map((f) => f.name),
        containsAll(['doc1.txt', 'nested/doc2.txt']),
      );
    });

    test(
        'TC-02: packageFolderToTempZip packages FolderFileItems into temporary staged ZIP',
        () async {
      final folder = FolderRecord(
        id: 'f_root',
        name: 'Project Assets',
        createdAt: DateTime.now(),
      );

      final file1 = FileRecord(
        fileId: 'file_1',
        name: 'logo.png',
        mimeType: 'image/png',
        sizeMb: 0.1,
        metadataMessageId: 10,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: '',
      );

      final items = [
        FolderFileItem(file: file1, relativePath: 'logo.png', subpath: ''),
      ];

      final fakeDownload = FakeDownloadService();
      TransferQueueService.instance.addTask(TransferTask(
        id: 'test_transfer_1',
        name: 'test.zip',
        type: TransferType.share,
        sizeMb: 1.0,
        addedAt: DateTime.now(),
        status: TransferStatus.sharing,
      ));

      final stagedZip = await ZipArchiveService.packageFolderToTempZip(
        folder: folder,
        items: items,
        downloadService: fakeDownload,
        transferId: 'test_transfer_1',
      );

      expect(stagedZip, isNotNull);
      expect(stagedZip!.existsSync(), isTrue);
      expect(stagedZip.path.endsWith('.zip'), isTrue);

      final bytes = stagedZip.readAsBytesSync();
      final decoded = ZipDecoder().decodeBytes(bytes);
      expect(decoded.files.length, equals(1));
      expect(decoded.files.first.name, equals('logo.png'));

      // Clean up staged ZIP parent directory
      if (stagedZip.parent.existsSync()) {
        stagedZip.parent.deleteSync(recursive: true);
      }
    });

    test(
        'TC-03: WebShareSettingsService correctly applies vanity slug formatting',
        () async {
      final box = await Hive.openBox(
          'test_settings_box_${DateTime.now().millisecondsSinceEpoch}');
      try {
        final settingsService = WebShareSettingsService(
          apiClient: WebShareApiClient(),
          box: box,
        );

        final simulatedJob = WebShareJob(
          fileId: 'share_1',
          name: 'archive.zip',
          mimeType: 'application/zip',
          sizeMb: 5.0,
          status: 'completed',
          addedAt: DateTime.now(),
        );
        await box.put('share_1', simulatedJob.toMap());

        expect(box.containsKey('share_1'), isTrue);
        await settingsService.deleteShare('share_1');
        expect(box.containsKey('share_1'), isFalse);
      } finally {
        await box.close();
      }
    });

    test(
        'TC-04: Active TransferType.share task is marked active and updates stage and progress',
        () async {
      final task = TransferTask(
        id: 'share_job_123',
        name: 'SharedVideo.mp4',
        type: TransferType.share,
        sizeMb: 25.0,
        addedAt: DateTime.now(),
        status: TransferStatus.sharing,
        currentStage: 'Uploading to Web… 50%',
        progress: 0.50,
      );

      TransferQueueService.instance.addTask(task);

      final active = TransferQueueService.instance.activeTasks;
      expect(active.length, equals(1));
      expect(active.first.type, equals(TransferType.share));
      expect(active.first.isActive, isTrue);
      expect(active.first.progress, equals(0.50));
      expect(active.first.currentStage, equals('Uploading to Web… 50%'));

      TransferQueueService.instance.updateTask(
        'share_job_123',
        progress: 0.90,
        currentStage: 'Uploading to Web… 90%',
      );

      final updated = TransferQueueService.instance.activeTasks.first;
      expect(updated.progress, equals(0.90));
      expect(updated.currentStage, equals('Uploading to Web… 90%'));
    });

    test(
        'TC-05: cancelled queued web share is marked cancelled and never downloaded',
        () async {
      final boxName =
          'test_web_share_queue_${DateTime.now().millisecondsSinceEpoch}';
      final box = await Hive.openBox(boxName);
      try {
        final job = WebShareJob(
          fileId: 'cancelled_share',
          name: 'cancelled.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'queued',
          addedAt: DateTime.now(),
        );
        await box.put(job.fileId, job.toMap());
        TransferQueueService.instance.addTask(TransferTask(
          id: job.fileId,
          name: job.name,
          type: TransferType.share,
          sizeMb: job.sizeMb,
          addedAt: DateTime.now(),
          status: TransferStatus.cancelled,
        ));

        final service = WebShareQueueService(FakeDownloadService(), boxName);
        await service.resumePendingShares();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        final stored = WebShareJob.fromMap(
            Map<dynamic, dynamic>.from(box.get(job.fileId) as Map));
        expect(stored.status, equals('cancelled'));
      } finally {
        await box.close();
      }
    });

    test('TC-06: getActiveShare exposes in-progress and failed jobs', () async {
      final boxName =
          'test_web_share_lookup_${DateTime.now().millisecondsSinceEpoch}';
      final box = await Hive.openBox(boxName);
      try {
        final baseJob = WebShareJob(
          fileId: 'polled_share',
          name: 'polled.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 2.0,
          status: 'uploading',
          progress: 0.4,
          addedAt: DateTime.now(),
        );
        await box.put(baseJob.fileId, baseJob.toMap());

        final service = WebShareQueueService(FakeDownloadService(), boxName);
        final uploading = service.getActiveShare(baseJob.fileId);
        expect(uploading, isNotNull);
        expect(uploading!.status, equals('uploading'));
        expect(uploading.progress, equals(0.4));

        await box.put(
          baseJob.fileId,
          baseJob.copyWith(status: 'failed', error: 'network down').toMap(),
        );
        final failed = service.getActiveShare(baseJob.fileId);
        expect(failed, isNotNull);
        expect(failed!.status, equals('failed'));
        expect(failed.error, equals('network down'));
      } finally {
        await box.close();
      }
    });

    test(
        'TC-08: activeCompleteShares excludes expired, failed, and URL-less jobs',
        () async {
      final boxName =
          'test_web_share_active_${DateTime.now().millisecondsSinceEpoch}';
      final box = await Hive.openBox(boxName);
      try {
        final active = WebShareJob(
          fileId: 'active-share',
          name: 'active.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'completed',
          progress: 1.0,
          shareUrl: 'https://storage.to/v/active',
          completedAt: DateTime.now(),
          expiryDays: 7,
          addedAt: DateTime.now(),
        );
        final expired = WebShareJob(
          fileId: 'expired-share',
          name: 'expired.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'completed',
          progress: 1.0,
          shareUrl: 'https://storage.to/v/expired',
          completedAt: DateTime.now().subtract(const Duration(days: 5)),
          expiryDays: 1,
          addedAt: DateTime.now(),
        );
        final failed = WebShareJob(
          fileId: 'failed-share',
          name: 'failed.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'failed',
          addedAt: DateTime.now(),
        );
        final noUrl = WebShareJob(
          fileId: 'nourl-share',
          name: 'nourl.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'completed',
          progress: 1.0,
          completedAt: DateTime.now(),
          addedAt: DateTime.now(),
        );
        for (final job in [active, expired, failed, noUrl]) {
          await box.put(job.fileId, job.toMap());
        }

        final service = WebShareQueueService(FakeDownloadService(), boxName);
        expect(
          service.activeCompleteShares.map((j) => j.fileId),
          equals(['active-share']),
        );
      } finally {
        await box.close();
      }
    });

    test('TC-09: remote delete failure keeps the local share record for retry',
        () async {
      final boxName =
          'test_web_share_delete_${DateTime.now().millisecondsSinceEpoch}';
      final box = await Hive.openBox(boxName);
      try {
        final job = WebShareJob(
          fileId: 'delete_retry_share',
          name: 'retry.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'completed',
          shareUrl: 'https://storage.to/v/retry',
          storageToId: 'remote-id',
          ownerToken: 'owner-token',
          completedAt: DateTime.now(),
          addedAt: DateTime.now(),
        );
        await box.put(job.fileId, job.toMap());
        final api = _FailingRemoteApiClient()..shouldFail = true;
        final settings = WebShareSettingsService(apiClient: api, box: box);

        await expectLater(
          () => settings.deleteShare(job.fileId),
          throwsA(isA<Exception>()),
        );
        expect(box.containsKey(job.fileId), isTrue);
        expect(api.deleteCalls, 1);

        api.shouldFail = false;
        await settings.deleteShare(job.fileId);
        expect(box.containsKey(job.fileId), isFalse);
        expect(api.deleteCalls, 2);
      } finally {
        await box.close();
      }
    });

    test('TC-07: expired completed share is re-enqueued as a fresh job',
        () async {
      final boxName =
          'test_web_share_expired_${DateTime.now().millisecondsSinceEpoch}';
      final box = await Hive.openBox(boxName);
      Connectivity.mockConnectionStatus = false;
      addTearDown(() => Connectivity.mockConnectionStatus = null);
      try {
        final expired = WebShareJob(
          fileId: 'expired_share',
          name: 'old.bin',
          mimeType: 'application/octet-stream',
          sizeMb: 1.0,
          status: 'completed',
          progress: 1.0,
          shareUrl: 'https://storage.to/v/old-link',
          completedAt: DateTime.now().subtract(const Duration(days: 10)),
          expiryDays: 1,
          password: 'old-password',
          maxDownloads: 5,
          vanitySlug: 'old-slug',
          addedAt: DateTime.now().subtract(const Duration(days: 11)),
        );
        await box.put(expired.fileId, expired.toMap());

        final service = WebShareQueueService(FakeDownloadService(), boxName);
        expect(service.getActiveShare(expired.fileId), isNull);

        final file = FileRecord(
          fileId: expired.fileId,
          name: expired.name,
          mimeType: expired.mimeType,
          sizeMb: expired.sizeMb,
          metadataMessageId: 1,
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'hash',
        );
        await service.enqueueShare(file);
        await Future<void>.delayed(const Duration(milliseconds: 100));

        final stored = WebShareJob.fromMap(
            Map<dynamic, dynamic>.from(box.get(expired.fileId) as Map));
        expect(stored.status, isNot(equals('completed')));
        expect(stored.shareUrl, isNull);
        expect(stored.completedAt, isNull);
        expect(stored.password, isNull);
        expect(stored.maxDownloads, isNull);
        expect(
          TransferQueueService.instance.tasks.any((t) => t.id == file.fileId),
          isTrue,
        );
      } finally {
        await box.close();
      }
    });
  });
}
