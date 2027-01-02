/*
 * File: zip_archive_cancel_native_test.dart
 * Description: Regression test ensuring native ZIP exports cancelled during save do not report completed.
 */

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/zip_archive_service.dart';
import 'package:telstorage/core/utils/native_save_helper.dart';

class _FakeDownloadService extends Fake implements DownloadServiceContract {
  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async {
    final target = explicitTargetPath!;
    final file = File(target);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(Uint8List.fromList([1, 2, 3, 4]));
    onProgress(1.0, 'Done');
    return SaveResult(savedPath: target, message: 'OK', success: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TransferQueueService.instance.clearAll();
    NotificationService.setMockInitialized(false);
  });

  tearDown(() {
    TransferQueueService.instance.clearAll();
  });

  test('cancellation during native save keeps the export cancelled', () async {
    final folder = FolderRecord(
      id: 'folder_zip_cancel',
      name: 'ProjectsZipCancel',
      createdAt: DateTime.now(),
    );
    final record = FileRecord(
      fileId: 'file_zip_cancel',
      name: 'readme.txt',
      mimeType: 'text/plain',
      sizeMb: 0.01,
      metadataMessageId: 1,
      uploadedAt: DateTime.now(),
      chunkCount: 1,
      sha256Hash: '',
    );
    final items = [
      FolderFileItem(file: record, relativePath: 'readme.txt', subpath: ''),
    ];
    final savedZip = File(
      await resolveTargetFilePath('${folder.name}.zip', subpath: 'zip'),
    );
    if (savedZip.existsSync()) savedZip.deleteSync();

    var cancellationScheduled = false;
    void onTasksChanged() {
      if (cancellationScheduled) return;
      for (final task in TransferQueueService.instance.tasks) {
        if (task.id.startsWith('zip_${folder.id}_') &&
            task.currentStage == 'Saving to Downloads…') {
          cancellationScheduled = true;
          scheduleMicrotask(() {
            TransferQueueService.instance
                .updateTask(task.id, status: TransferStatus.cancelled);
          });
        }
      }
    }

    TransferQueueService.instance.tasksNotifier.addListener(onTasksChanged);
    try {
      final result = await ZipArchiveService.exportFolderAsZip(
        folder: folder,
        items: items,
        downloadService: _FakeDownloadService(),
      );

      expect(result, isNull);
      final task = TransferQueueService.instance.tasks
          .firstWhere((t) => t.id.startsWith('zip_${folder.id}_'));
      expect(task.status, equals(TransferStatus.cancelled));
      expect(savedZip.existsSync(), isFalse);
    } finally {
      TransferQueueService.instance.tasksNotifier
          .removeListener(onTasksChanged);
      if (savedZip.existsSync()) savedZip.deleteSync();
    }
  });
}
