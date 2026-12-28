/*
 * File: web_share_settings_failure_test.dart
 * Description: Regression test ensuring failed share security settings fail the share instead of completing an unprotected link.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _FakeDownloadService extends Fake implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(1.0, 'Downloaded');
    return Uint8List.fromList([1, 2, 3, 4]);
  }
}

class _FailingPasswordApiClient extends Fake implements WebShareApiClient {
  int passwordCalls = 0;
  int deleteCalls = 0;
  String? cancelTaskId;
  String? cancelDuringUploadTaskId;

  @override
  Future<String> getOrCreateVisitorToken() async => 'visitor-token';

  @override
  Future<Map<String, dynamic>> uploadToStorageTo({
    required Uint8List bytes,
    required String transferId,
    required String filename,
    required String mimeType,
    required String visitorToken,
    required void Function(double pct) onProgress,
  }) async {
    onProgress(1.0);
    final cancelId = cancelDuringUploadTaskId;
    if (cancelId != null) {
      TransferQueueService.instance
          .updateTask(cancelId, status: TransferStatus.cancelled);
    }
    return {
      'id': 'remote-id',
      'share_url': 'https://storage.to/v/remote',
      'owner_token': 'owner-token',
    };
  }

  @override
  Future<bool> setPasswordRemote(
    String storageToId,
    String ownerToken,
    String password,
  ) async {
    passwordCalls++;
    final cancelId = cancelTaskId;
    if (cancelId != null) {
      TransferQueueService.instance
          .updateTask(cancelId, status: TransferStatus.cancelled);
    }
    return false;
  }

  @override
  Future<void> deleteShareRemote(String storageToId, String ownerToken) async {
    deleteCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('web_share_settings_fail_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    Connectivity.mockConnectionStatus = true;
    NotificationService.recordCompletionForTesting = true;
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    Connectivity.mockConnectionStatus = null;
    NotificationService.recordCompletionForTesting = false;
    TransferQueueService.instance.clearAll();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('password setting failure fails the share instead of completing it',
      () async {
    final boxName =
        'web_share_settings_fail_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final file = FileRecord(
        fileId: 'settings_fail_file',
        name: 'doc.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        metadataMessageId: 1,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final api = _FailingPasswordApiClient();
      final service = WebShareQueueService(
        _FakeDownloadService(),
        boxName,
        apiClient: api,
      );

      await service.enqueueShare(file, password: 'secret');
      for (var i = 0; i < 100; i++) {
        final raw = box.get(file.fileId);
        TransferTask? task;
        for (final candidate in TransferQueueService.instance.tasks) {
          if (candidate.id == file.fileId) {
            task = candidate;
            break;
          }
        }
        if (raw != null &&
            task != null &&
            task.status == TransferStatus.failed) {
          final job =
              WebShareJob.fromMap(Map<dynamic, dynamic>.from(raw as Map));
          if (job.status == 'failed') break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final stored = WebShareJob.fromMap(
          Map<dynamic, dynamic>.from(box.get(file.fileId) as Map));
      expect(api.passwordCalls, equals(1));
      expect(api.deleteCalls, equals(1));
      expect(stored.status, equals('failed'));
      expect(stored.shareUrl, isNull);
      expect(stored.error, contains('Failed password update'));
      expect(stored.completedAt, isNull);
      final task = TransferQueueService.instance.tasks
          .firstWhere((task) => task.id == file.fileId);
      expect(task.status, equals(TransferStatus.failed));
    } finally {
      await box.close();
    }
  });

  test(
      'cancellation during upload removes the remote share and stays cancelled',
      () async {
    final boxName =
        'web_share_cancel_upload_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final file = FileRecord(
        fileId: 'cancelled_during_upload_file',
        name: 'cancel_upload.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        metadataMessageId: 1,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final api = _FailingPasswordApiClient()
        ..cancelDuringUploadTaskId = file.fileId;
      final service = WebShareQueueService(
        _FakeDownloadService(),
        boxName,
        apiClient: api,
      );

      await service.enqueueShare(file);
      for (var i = 0; i < 100; i++) {
        final raw = box.get(file.fileId);
        if (raw != null) {
          final job =
              WebShareJob.fromMap(Map<dynamic, dynamic>.from(raw as Map));
          if (job.status == 'cancelled') break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final stored = WebShareJob.fromMap(
          Map<dynamic, dynamic>.from(box.get(file.fileId) as Map));
      expect(api.deleteCalls, equals(1));
      expect(stored.status, equals('cancelled'));
      expect(stored.shareUrl, isNull);
      expect(stored.completedAt, isNull);
      final task = TransferQueueService.instance.tasks
          .firstWhere((task) => task.id == file.fileId);
      expect(task.status, equals(TransferStatus.cancelled));
    } finally {
      await box.close();
    }
  });

  test('cancelled share after upload removes the remote share', () async {
    final boxName =
        'web_share_cancel_cleanup_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final file = FileRecord(
        fileId: 'cancelled_share_file',
        name: 'cancel.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        metadataMessageId: 1,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final api = _FailingPasswordApiClient()..cancelTaskId = file.fileId;
      final service = WebShareQueueService(
        _FakeDownloadService(),
        boxName,
        apiClient: api,
      );

      await service.enqueueShare(file, password: 'secret');
      for (var i = 0; i < 100; i++) {
        final raw = box.get(file.fileId);
        if (raw != null) {
          final job =
              WebShareJob.fromMap(Map<dynamic, dynamic>.from(raw as Map));
          if (job.status == 'cancelled') break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final stored = WebShareJob.fromMap(
          Map<dynamic, dynamic>.from(box.get(file.fileId) as Map));
      expect(api.deleteCalls, equals(1));
      expect(stored.status, equals('cancelled'));
      expect(stored.shareUrl, isNull);
      final task = TransferQueueService.instance.tasks
          .firstWhere((task) => task.id == file.fileId);
      expect(task.status, equals(TransferStatus.cancelled));
    } finally {
      await box.close();
    }
  });
}
