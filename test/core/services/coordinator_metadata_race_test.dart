/*
 * File: coordinator_metadata_race_test.dart
 * Description: Regression test ensuring debounced metadata flushes do not overwrite concurrent folder changes.
 */

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/folder_partition.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_partition_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/metadata_sync_coordinator.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _WireTelegram extends Fake implements TelegramService {}

class _NoopPartitionService extends MetadataPartitionService {
  _NoopPartitionService() : super(_WireTelegram());

  @override
  Future<void> saveFileRefsToPartition(
    AppMetadata meta,
    String folderId,
    List<FileRef> newRefs,
  ) async {}

  @override
  Future<void> removeFileRefFromPartition(
    AppMetadata meta,
    String folderId,
    String fileId,
  ) async {}
}

class _RecordingHive extends Fake implements HiveService {
  @override
  Future<void> saveFolder(FolderRecord record) async {}
}

class _RacingMetadataService extends MetadataService {
  _RacingMetadataService() : super(_WireTelegram());

  final List<Completer<void>> updateGates = [];
  AppMetadata current = AppMetadata(
    owner: 'owner@example.com',
    storageUsedMb: 0,
    totalFiles: 0,
    metadataMessageId: 0,
    folders: [],
    categories: {},
    lastSynced: DateTime(2026),
  );

  @override
  Future<AppMetadata> fetch() async => current;

  @override
  Future<void> update(AppMetadata meta) async {
    final gate = Completer<void>();
    updateGates.add(gate);
    await gate.future;
    current = meta;
  }

  @override
  Future<FolderPartition?> fetchFolderPartition(String folderId) async => null;

  @override
  Future<void> updatePartitionFiles(
    AppMetadata meta,
    String folderId,
    List<FileRef> files,
  ) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('metadata flush preserves a folder created concurrently', () async {
    final metadata = _RacingMetadataService();
    final coordinator = MetadataSyncCoordinator(
      metadata,
      _NoopPartitionService(),
    );
    final manager = FileManagerService(
      metadata,
      _WireTelegram(),
      _RecordingHive(),
    );
    coordinator.enqueueAddFile(
      {
        'file_id': 'file_1',
        'name': 'photo.jpg',
        'size_mb': 1.0,
        'mime_type': 'image/jpeg',
        'metadata_file_id': 'meta_file_1',
        'chunk_count': 1,
        'sha256': 'hash_1',
      },
      debounce: false,
    );

    final flushFuture = coordinator.flush();
    for (var i = 0; i < 100 && metadata.updateGates.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(metadata.updateGates, hasLength(1));

    final createFuture = manager.createFolder('Beta', folderId: 'folder_b');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (metadata.updateGates.length > 1) {
      metadata.updateGates[1].complete();
      await Future<void>.delayed(Duration.zero);
    }
    metadata.updateGates[0].complete();
    for (var i = 0; i < 100 && metadata.updateGates.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    if (metadata.updateGates.length > 1 &&
        !metadata.updateGates[1].isCompleted) {
      metadata.updateGates[1].complete();
    }
    await Future.wait([flushFuture, createFuture]);

    expect(
      metadata.current.folders.map((folder) => folder.id).toSet(),
      contains('folder_b'),
      reason: 'metadata flush must not overwrite concurrent folder creates',
    );
    expect(metadata.current.totalFiles, equals(1));
  });
}
