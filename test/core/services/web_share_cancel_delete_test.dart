/*
 * File: web_share_cancel_delete_test.dart
 * Description: Regression tests ensuring cancelled or deleted web share jobs
 * are not resurrected by in-flight progress, failure, or settings writes.
 */

import 'dart:async';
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
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/services/web_share_settings_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _GatedDownloadService extends Fake implements DownloadServiceContract {
  final started = Completer<void>();
  final gate = Completer<void>();
  final finished = Completer<void>();

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    if (!started.isCompleted) started.complete();
    try {
      await gate.future;
      onProgress(0.5, 'Downloading…');
      throw Exception('Download cancelled by user');
    } finally {
      if (!finished.isCompleted) finished.complete();
    }
  }
}

class _QueueApiClient extends Fake implements WebShareApiClient {
  @override
  Future<String> getOrCreateVisitorToken() async => 'visitor-token';
}

class _BytesDownloadService extends Fake implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(0.5, 'Downloading…');
    return Uint8List.fromList([1, 2, 3]);
  }
}

class _GatedUploadApiClient extends Fake implements WebShareApiClient {
  final started = Completer<void>();
  final gate = Completer<Map<String, dynamic>>();
  final deleted = <String>[];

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
  }) {
    onProgress(0.5);
    if (!started.isCompleted) started.complete();
    return gate.future;
  }

  @override
  Future<void> deleteShareRemote(String storageToId, String ownerToken) async {
    deleted.add(storageToId);
  }
}

class _DelayedSettingsApiClient extends Fake implements WebShareApiClient {
  final passwordStarted = Completer<void>();
  final passwordResult = Completer<bool>();

  @override
  Future<bool> setPasswordRemote(
    String storageToId,
    String ownerToken,
    String password,
  ) {
    if (!passwordStarted.isCompleted) passwordStarted.complete();
    return passwordResult.future;
  }

  @override
  Future<void> deleteShareRemote(String storageToId, String ownerToken) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('web_share_cancel_delete_');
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
    ServiceLocator.instance.setInitializedForTesting(false);
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    Connectivity.mockConnectionStatus = null;
    NotificationService.recordCompletionForTesting = false;
    ServiceLocator.instance.setInitializedForTesting(false);
    TransferQueueService.instance.clearAll();
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test(
      'cancelled and deleted share is not resurrected by progress or failure writes',
      () async {
    final boxName =
        'web_share_cancel_delete_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    final download = _GatedDownloadService();
    final service = WebShareQueueService(
      download,
      boxName,
      apiClient: _QueueApiClient(),
    );
    final file = FileRecord(
      fileId: 'cancelled_deleted_share',
      name: 'cancel.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      metadataMessageId: 1,
      metadataFileId: 'meta-id',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    await service.enqueueShare(file);
    await download.started.future.timeout(const Duration(seconds: 2));
    expect(box.containsKey(file.fileId), isTrue);

    TransferQueueService.instance.cancelTask(file.fileId);
    await service.deleteShare(file.fileId);
    expect(box.containsKey(file.fileId), isFalse);

    download.gate.complete();
    await download.finished.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(
      box.containsKey(file.fileId),
      isFalse,
      reason: 'Deleted share must not be recreated by late job writes',
    );
  });

  test('deleting an in-progress share cancels upload and cleans up remote copy',
      () async {
    final boxName =
        'web_share_active_delete_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    final api = _GatedUploadApiClient();
    final service = WebShareQueueService(
      _BytesDownloadService(),
      boxName,
      apiClient: api,
    );
    final file = FileRecord(
      fileId: 'active_deleted_share',
      name: 'active.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      metadataMessageId: 1,
      metadataFileId: 'meta-id',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    await service.enqueueShare(file);
    await api.started.future.timeout(const Duration(seconds: 2));

    await service.deleteShare(file.fileId);
    expect(box.containsKey(file.fileId), isFalse);

    api.gate.complete({
      'id': 'remote-new-id',
      'share_url': 'https://storage.to/x',
      'owner_token': 'owner-new-token',
    });
    for (var i = 0; i < 50 && api.deleted.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(api.deleted, contains('remote-new-id'));
    expect(box.containsKey(file.fileId), isFalse);
    final task = TransferQueueService.instance.tasks
        .firstWhere((t) => t.id == file.fileId);
    expect(task.status, TransferStatus.cancelled);
  });

  test('deleted share is not resurrected by a late settings update', () async {
    final boxName =
        'web_share_settings_delete_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    final api = _DelayedSettingsApiClient();
    final settings = WebShareSettingsService(apiClient: api, box: box);
    final job = WebShareJob(
      fileId: 'deleted_settings_share',
      name: 'settings.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      status: 'completed',
      progress: 1.0,
      shareUrl: 'https://storage.to/v/settings',
      ownerToken: 'owner-token',
      storageToId: 'remote-id',
      completedAt: DateTime.now(),
      addedAt: DateTime.now(),
    );
    await box.put(job.fileId, job.toMap());

    final update = settings.setPassword(job.fileId, 'new-secret');
    await api.passwordStarted.future.timeout(const Duration(seconds: 2));
    await settings.deleteShare(job.fileId);
    expect(box.containsKey(job.fileId), isFalse);

    api.passwordResult.complete(true);
    await update.timeout(const Duration(seconds: 2));

    expect(
      box.containsKey(job.fileId),
      isFalse,
      reason: 'Settings update must not recreate a deleted share record',
    );
  });
}
