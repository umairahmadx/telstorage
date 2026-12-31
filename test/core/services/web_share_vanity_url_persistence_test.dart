/*
 * File: web_share_vanity_url_persistence_test.dart
 * Description: Regression test ensuring applied vanity slug URL survives share completion.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/services/web_share_settings_service.dart';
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

class _VanityShareApiClient extends Fake implements WebShareApiClient {
  int aliasCalls = 0;
  String? lastSlug;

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
    return {
      'id': 'remote-id',
      'share_url': 'https://storage.to/v/remote-id',
      'owner_token': 'owner-token',
    };
  }

  @override
  Future<bool> setVanitySlugRemote(
    String storageToId,
    String ownerToken,
    String vanitySlug,
  ) async {
    aliasCalls++;
    lastSlug = vanitySlug;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('web_share_vanity_');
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

  test('completed share keeps the formatted vanity URL from settings',
      () async {
    final boxName = 'web_share_vanity_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final file = FileRecord(
        fileId: 'vanity_share_file',
        name: 'vanity.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        metadataMessageId: 1,
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final api = _VanityShareApiClient();
      final service = WebShareQueueService(
        _FakeDownloadService(),
        boxName,
        apiClient: api,
      );

      await service.enqueueShare(file, vanitySlug: 'My Slug');
      for (var i = 0; i < 100; i++) {
        final raw = box.get(file.fileId);
        if (raw != null) {
          final job =
              WebShareJob.fromMap(Map<dynamic, dynamic>.from(raw as Map));
          if (job.status == 'completed') break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final stored = WebShareJob.fromMap(
          Map<dynamic, dynamic>.from(box.get(file.fileId) as Map));
      expect(api.aliasCalls, equals(1));
      expect(stored.status, equals('completed'));
      expect(stored.vanitySlug, equals('my-slug'));
      expect(stored.shareUrl, equals('https://storage.to/v/my-slug'));
    } finally {
      await box.close();
    }
  });

  test('vanity slug preserves underscores allowed by the share form', () async {
    final boxName =
        'web_share_vanity_underscore_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final job = WebShareJob(
        fileId: 'vanity_underscore_file',
        name: 'vanity.bin',
        mimeType: 'application/octet-stream',
        sizeMb: 1.0,
        status: 'completed',
        progress: 1.0,
        shareUrl: 'https://storage.to/v/remote-id',
        ownerToken: 'owner-token',
        storageToId: 'remote-id',
        completedAt: DateTime.now(),
        addedAt: DateTime.now(),
      );
      await box.put(job.fileId, job.toMap());
      final api = _VanityShareApiClient();
      final settings = WebShareSettingsService(apiClient: api, box: box);

      await settings.setVanitySlug(job.fileId, 'My_Custom_Alias');

      expect(api.aliasCalls, equals(1));
      expect(api.lastSlug, equals('my_custom_alias'));
      final stored = WebShareJob.fromMap(
          Map<dynamic, dynamic>.from(box.get(job.fileId) as Map));
      expect(stored.vanitySlug, equals('my_custom_alias'));
      expect(
        stored.shareUrl,
        equals('https://storage.to/v/my_custom_alias'),
      );
    } finally {
      await box.close();
    }
  });
}
