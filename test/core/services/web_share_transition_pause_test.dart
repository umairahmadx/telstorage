/*
 * File: web_share_transition_pause_test.dart
 * Description: Regression test ensuring pausing a share during download is preserved when upload starts.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';

class _PausingDownloadService extends Fake implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(0.5, 'Downloading…');
    TransferQueueService.instance.updateTask(
      record.fileId,
      status: TransferStatus.paused,
    );
    return Uint8List.fromList([1, 2, 3, 4]);
  }
}

class _RecordingUploadApiClient extends Fake implements WebShareApiClient {
  TransferStatus? statusAtUploadStart;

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
    final task = TransferQueueService.instance.tasks
        .firstWhere((task) => task.id == transferId);
    statusAtUploadStart = task.status;
    onProgress(0.5);
    if (task.status == TransferStatus.paused) {
      TransferQueueService.instance.resumeTask(transferId);
    }
    return {
      'id': 'share-1',
      'share_url': 'https://storage.to/s/share-1',
      'owner_token': 'owner-token',
    };
  }
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Condition was not met');
}

Future<void> _closeBox(Box box) async {
  if (box.isOpen) await box.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box filesBox;
  late Box foldersBox;

  setUp(() async {
    tempDir =
        Directory.systemTemp.createTempSync('web_share_transition_pause_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    filesBox = await Hive.openBox<FileRecord>(AppConstants.filesBox);
    foldersBox = await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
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
    await _closeBox(filesBox);
    await _closeBox(foldersBox);
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('paused share download preserves paused status when upload starts',
      () async {
    final boxName =
        'web_share_transition_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    addTearDown(() async {
      if (box.isOpen) await box.close();
    });
    final api = _RecordingUploadApiClient();
    final service = WebShareQueueService(
      _PausingDownloadService(),
      boxName,
      apiClient: api,
    );
    final file = FileRecord(
      fileId: 'paused_transition_share',
      name: 'paused.bin',
      mimeType: 'application/octet-stream',
      sizeMb: 1.0,
      metadataMessageId: 1,
      metadataFileId: 'meta-id',
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    await service.enqueueShare(file);
    await _waitUntil(() => api.statusAtUploadStart != null);

    expect(api.statusAtUploadStart, equals(TransferStatus.paused));
    await _waitUntil(() => box.get(file.fileId)?['status'] == 'completed');
    await _waitUntil(
      () => TransferQueueService.instance.tasks.any(
        (task) =>
            task.id == file.fileId && task.status == TransferStatus.completed,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
}
