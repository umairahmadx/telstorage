/*
 * File: storage_repository_dotfile_copy_test.dart
 * Description: Regression test ensuring copied hidden dotfiles keep their leading dot and naming suffix.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/pending_action.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/sync_queue_service.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _MemoryHive extends Fake implements HiveService {
  final Map<String, FileRecord> files = {};
  final List<FileRecord> saved = [];

  @override
  FileRecord? getFile(String fileId) => files[fileId];

  @override
  List<FileRecord> get allFiles => files.values.toList();

  @override
  Future<void> saveFile(FileRecord record) async {
    files[record.fileId] = record;
    saved.add(record);
  }
}

class _FakeFileManager extends Fake implements FileManagerService {}

class _FakeMetadataService extends Fake implements MetadataService {}

class _NoopSyncQueue extends Fake implements SyncQueueService {
  @override
  Future<void> processQueue({bool force = false}) async {}
}

FileRecord _record(String id, String name) => FileRecord(
      fileId: id,
      name: name,
      metadataMessageId: 1,
      metadataFileId: 'meta_$id',
      sizeMb: 1.0,
      mimeType: 'text/plain',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash_$id',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('dotfile_copy_test_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(PendingActionAdapter());
    }
    await Hive.openBox<PendingAction>(AppConstants.pendingActionsBox);
    ServiceLocator.instance.setSyncQueueForTesting(_NoopSyncQueue());
  });

  setUp(() async {
    await Hive.box<PendingAction>(AppConstants.pendingActionsBox).clear();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('copying hidden dotfiles preserves leading dot and extension', () async {
    final hive = _MemoryHive();
    final env = _record('env_file', '.env');
    final envLocal = _record('env_local_file', '.env.local');
    await hive.saveFile(env);
    await hive.saveFile(envLocal);
    hive.saved.clear();
    final repo = StorageRepository(
      hive,
      _FakeFileManager(),
      _FakeMetadataService(),
    );

    final envCopy = await repo.copyFile(env.fileId, null);
    final envLocalCopy = await repo.copyFile(envLocal.fileId, null);

    expect(envCopy.isSuccess, isTrue);
    expect(envLocalCopy.isSuccess, isTrue);
    expect(hive.saved.map((f) => f.name), ['.env_copy', '.env_copy.local']);
  });
}
