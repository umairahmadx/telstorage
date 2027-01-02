/*
 * File: zip_download_failure_test.dart
 * Description: Regression test ensuring folder ZIP packaging stops when an item download reports failure.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/zip_archive_service.dart';

class _FailingSaveDownloadService extends Fake
    implements DownloadServiceContract {
  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) async =>
      const SaveResult(success: false, message: 'disk write failed');
}

void main() {
  test('folder ZIP packaging fails when an item download fails', () async {
    const transferId = 'zip_download_failure_task';
    final now = DateTime(2026, 1, 1);
    TransferQueueService.instance.clearAll();
    addTearDown(TransferQueueService.instance.clearAll);
    TransferQueueService.instance.addTask(TransferTask(
      id: transferId,
      name: 'Docs.zip',
      type: TransferType.download,
      sizeMb: 1,
      addedAt: now,
      status: TransferStatus.downloading,
    ));
    final folder = FolderRecord(id: 'folder-1', name: 'Docs', createdAt: now);
    final item = FolderFileItem(
      file: FileRecord(
        fileId: 'file-1',
        name: 'doc.txt',
        folderId: folder.id,
        metadataMessageId: 1,
        sizeMb: 1,
        mimeType: 'text/plain',
        uploadedAt: now,
        chunkCount: 1,
        sha256Hash: 'hash',
      ),
      relativePath: 'doc.txt',
      subpath: '',
    );

    await expectLater(
      ZipArchiveService.packageFolderToTempZip(
        folder: folder,
        items: [item],
        downloadService: _FailingSaveDownloadService(),
        transferId: transferId,
      ),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('disk write failed'))),
    );
  });
}
