/*
 * File: web_zip_export_test.dart
 * Description: Unit tests for in-memory ZIP packaging of folder items on web.
 */

import 'dart:typed_data';

import 'package:archive/archive_io.dart';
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
import 'package:telstorage/core/services/web_zip_export.dart';

class _FakeDownloadService implements DownloadServiceContract {
  @override
  Future<Uint8List> downloadFile(
    FileRecord file,
    void Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(1.0, 'Done');
    return Uint8List.fromList(file.name.codeUnits);
  }

  @override
  Future<SaveResult> saveAndOpen(
    Uint8List bytes,
    String filename, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) =>
      throw UnimplementedError();

  @override
  Future<SaveResult> downloadFileToDisk(
    FileRecord record,
    void Function(double progress, String status) onProgress, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
    RequestPriority priority = RequestPriority.normal,
    String? explicitTargetPath,
  }) =>
      throw UnimplementedError();
}

class _CancelOnSaveDownloadService extends _FakeDownloadService {
  final String folderId;

  _CancelOnSaveDownloadService(this.folderId);

  @override
  Future<SaveResult> saveAndOpen(
    Uint8List bytes,
    String filename, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    final prefix = 'zip_${folderId}_';
    for (final task in TransferQueueService.instance.tasks) {
      if (task.id.startsWith(prefix)) {
        TransferQueueService.instance.updateTask(
          task.id,
          status: TransferStatus.cancelled,
        );
      }
    }
    return const SaveResult(
      savedPath: 'web_download.zip',
      message: 'Download started',
      success: true,
    );
  }
}

FileRecord _record(String name) => FileRecord(
      fileId: name,
      name: name,
      mimeType: 'text/plain',
      sizeMb: 0.001,
      metadataMessageId: 1,
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'h',
    );

void main() {
  tearDown(() => TransferQueueService.instance.clearAll());

  test(
    'buildZipBytes downloads every item and disambiguates duplicate paths',
    () async {
      const transferId = 'test_share_zip_1';
      TransferQueueService.instance.addTask(
        TransferTask(
          id: transferId,
          name: 'folder.zip',
          type: TransferType.share,
          sizeMb: 1,
          addedAt: DateTime.now(),
          status: TransferStatus.sharing,
        ),
      );

      final items = [
        FolderFileItem(
          file: _record('a.txt'),
          relativePath: 'doc.txt',
          subpath: '',
        ),
        FolderFileItem(
          file: _record('b.txt'),
          relativePath: 'doc.txt',
          subpath: '',
        ),
        FolderFileItem(
          file: _record('c.txt'),
          relativePath: 'nested/c.txt',
          subpath: 'nested',
        ),
      ];

      final progress = <double>[];
      final zip = await WebZipExport.buildZipBytes(
        items: items,
        downloadService: _FakeDownloadService(),
        transferId: transferId,
        onProgress: (p, _) => progress.add(p),
      );

      final archive = ZipDecoder().decodeBytes(zip);
      expect(
        archive.files.map((f) => f.name),
        containsAll(['doc.txt', 'doc (1).txt', 'nested/c.txt']),
      );
      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
    },
  );

  test('exportFolderAsZip rejects an empty folder without downloading',
      () async {
    final folder = FolderRecord(
      id: 'empty-folder',
      name: 'Empty Folder',
      createdAt: DateTime(2026, 1, 1),
    );

    final result = await WebZipExport.exportFolderAsZip(
      folder: folder,
      items: const [],
      downloadService: _FakeDownloadService(),
    );

    expect(result, isNull);
    final tasks = TransferQueueService.instance.tasks;
    expect(tasks, hasLength(1));
    expect(tasks.single.status, equals(TransferStatus.failed));
    expect(tasks.single.error, equals('Folder contains no files to archive'));
  });

  test('buildZipBytes throws when the transfer was cancelled', () async {
    expect(
      () => WebZipExport.buildZipBytes(
        items: [
          FolderFileItem(
            file: _record('a.txt'),
            relativePath: 'a.txt',
            subpath: '',
          ),
        ],
        downloadService: _FakeDownloadService(),
        transferId: 'missing_task',
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('cancellation during browser save keeps the export cancelled', () async {
    final folder = FolderRecord(
      id: 'cancel-save-folder',
      name: 'Cancelled Folder',
      createdAt: DateTime(2026, 1, 1),
    );

    final result = await WebZipExport.exportFolderAsZip(
      folder: folder,
      items: [
        FolderFileItem(
          file: _record('a.txt'),
          relativePath: 'a.txt',
          subpath: '',
        ),
      ],
      downloadService: _CancelOnSaveDownloadService(folder.id),
    );

    expect(result, isNull);
    final tasks = TransferQueueService.instance.tasks
        .where((t) => t.id.startsWith('zip_${folder.id}_'))
        .toList();
    expect(tasks, hasLength(1));
    expect(tasks.single.status, equals(TransferStatus.cancelled));
  });
}
