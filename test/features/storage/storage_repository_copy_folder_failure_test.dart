/*
 * File: storage_repository_copy_folder_failure_test.dart
 * Description: Regression tests ensuring folder copy propagates folder-creation and file-copy failures.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FakeFileManager extends Fake implements FileManagerService {}

class _FakeMetadataService extends Fake implements MetadataService {}

class _FailingFolderCopyRepository extends StorageRepository {
  final Result<String> createResult;
  final Result<void> copyResult;

  _FailingFolderCopyRepository(
    HiveService hive,
    this.createResult,
    this.copyResult,
  ) : super(hive, _FakeFileManager(), _FakeMetadataService());

  @override
  Future<Result<String>> createFolder(String name, {String? parentId}) async =>
      createResult;

  @override
  Future<Result<void>> copyFile(String fileId, String? targetFolderId) async =>
      copyResult;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('folder_copy_failure_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
  });

  setUp(() async {
    await Hive.box<FileRecord>(AppConstants.filesBox).clear();
    await Hive.box<FolderRecord>(AppConstants.foldersBox).clear();
    await HiveService.instance.saveFolder(
      FolderRecord(
        id: 'src',
        name: 'Camera',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
    await HiveService.instance.saveFile(
      FileRecord(
        fileId: 'file-1',
        name: 'photo.jpg',
        folderId: 'src',
        metadataMessageId: 1,
        sizeMb: 1,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash',
      ),
    );
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('folder copy propagates folder creation failure', () async {
    final repo = _FailingFolderCopyRepository(
      HiveService.instance,
      const Failure(UnknownFailure('folder create failed')),
      const Success(null),
    );

    await expectLater(
      repo.copyFolder('src', null),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('folder create failed'))),
    );
  });

  test('folder copy propagates nested file copy failure', () async {
    final repo = _FailingFolderCopyRepository(
      HiveService.instance,
      const Success('copied-folder'),
      const Failure(UnknownFailure('file copy failed')),
    );

    await expectLater(
      repo.copyFolder('src', null),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('file copy failed'))),
    );
  });
}
