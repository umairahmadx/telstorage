/*
 * File: web_share_requeue_settings_test.dart
 * Description: Regression tests ensuring re-enqueued failed shares clear previous security settings.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/services/web_share_settings_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _FakeDownloadService extends Fake implements DownloadServiceContract {}

class _FakeShareApiClient extends Fake implements WebShareApiClient {
  bool lastWasNull = false;

  @override
  Future<bool> setMaxDownloadsRemote(
    String storageToId,
    String ownerToken,
    int? maxDownloads,
  ) async {
    lastWasNull = maxDownloads == null;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box box;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('web_share_requeue_test_');
    Hive.init(tempDir.path);
    Connectivity.mockConnectionStatus = false;
  });

  setUp(() async {
    box = await Hive.openBox(
      'web_share_requeue_${DateTime.now().microsecondsSinceEpoch}',
    );
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    await box.close();
    TransferQueueService.instance.clearAll();
  });

  tearDownAll(() async {
    Connectivity.mockConnectionStatus = null;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('re-sharing a failed job clears previous share settings', () async {
    final failed = WebShareJob(
      fileId: 'failed_share',
      name: 'retry.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      status: 'failed',
      error: 'network down',
      password: 'old-password',
      maxDownloads: 5,
      expiryDays: 1,
      vanitySlug: 'old-slug',
      addedAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    await box.put(failed.fileId, failed.toMap());

    final service = WebShareQueueService(_FakeDownloadService(), box.name);
    final file = FileRecord(
      fileId: failed.fileId,
      name: failed.name,
      mimeType: failed.mimeType,
      sizeMb: failed.sizeMb,
      metadataMessageId: 1,
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    await service.enqueueShare(file);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final stored = WebShareJob.fromMap(
      Map<dynamic, dynamic>.from(box.get(failed.fileId) as Map),
    );
    expect(stored.password, isNull);
    expect(stored.maxDownloads, isNull);
    expect(stored.expiryDays, isNull);
    expect(stored.vanitySlug, isNull);
  });

  test('clearing max downloads clears the persisted limit', () async {
    final job = WebShareJob(
      fileId: 'limit_share',
      name: 'limit.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      status: 'completed',
      progress: 1.0,
      shareUrl: 'https://storage.to/v/limit',
      ownerToken: 'owner',
      storageToId: 'remote-id',
      maxDownloads: 5,
      completedAt: DateTime.now(),
      addedAt: DateTime.now(),
    );
    await box.put(job.fileId, job.toMap());
    final api = _FakeShareApiClient();
    final settings = WebShareSettingsService(apiClient: api, box: box);

    await settings.setMaxDownloads(job.fileId, null);

    expect(api.lastWasNull, isTrue);
    final stored = WebShareJob.fromMap(
      Map<dynamic, dynamic>.from(box.get(job.fileId) as Map),
    );
    expect(stored.maxDownloads, isNull);
  });
}
