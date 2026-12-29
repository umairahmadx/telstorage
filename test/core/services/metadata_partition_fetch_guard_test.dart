/*
 * File: metadata_partition_fetch_guard_test.dart
 * Description: Regression test ensuring partition write failures never overwrite existing folder metadata with an empty list.
 */

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/services/lru_folder_cache_service.dart';
import 'package:telstorage/core/services/metadata_partition_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _FailingPartitionTelegram extends Fake implements TelegramService {
  int uploadCalls = 0;
  final List<int> deletedMessageIds = [];

  @override
  Future<String> getFileIdOfMessage(int messageId) async {
    throw Exception('socket timeout while resolving partition message');
  }

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    throw Exception('socket timeout while downloading partition');
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    return {'message_id': 999, 'file_id': 'new_partition'};
  }

  @override
  Future<void> deleteMessage(int messageId) async {
    deletedMessageIds.add(messageId);
  }
}

AppMetadata _metadataWithFolderPartition(String folderId, int messageId) {
  return AppMetadata(
    owner: 'owner@example.com',
    storageUsedMb: 1,
    totalFiles: 1,
    metadataMessageId: 10,
    folders: const [],
    folderPartitionsMap: {folderId: messageId},
    recentFiles: const [],
    categories: const {},
    lastSynced: DateTime.now(),
  );
}

FileRef _ref(String fileId, String folderId) {
  return FileRef(
    fileId: fileId,
    metaFileId: 'meta_$fileId',
    name: '$fileId.txt',
    folderId: folderId,
  );
}

void main() {
  setUp(() {
    LruFolderCacheService.instance.clear();
  });

  test(
      'saveFileRefsToPartition fails instead of wiping an unreadable partition',
      () async {
    final telegram = _FailingPartitionTelegram();
    final service = MetadataPartitionService(telegram);
    final meta = _metadataWithFolderPartition('folder_a', 42);

    await expectLater(
      () => service.saveFileRefsToPartition(
        meta,
        'folder_a',
        [_ref('new_file', 'folder_a')],
      ),
      throwsA(isA<StateError>()),
    );

    expect(telegram.uploadCalls, equals(0));
    expect(telegram.deletedMessageIds, isEmpty);
    expect(meta.folderPartitionsMap['folder_a'], equals(42));
  });

  test('removeFileRefFromPartition fails instead of leaving a stale ref',
      () async {
    final telegram = _FailingPartitionTelegram();
    final service = MetadataPartitionService(telegram);
    final meta = _metadataWithFolderPartition('folder_b', 43);

    await expectLater(
      () => service.removeFileRefFromPartition(meta, 'folder_b', 'old_file'),
      throwsA(isA<StateError>()),
    );

    expect(telegram.uploadCalls, equals(0));
    expect(meta.folderPartitionsMap['folder_b'], equals(43));
  });

  test(
      'updatePartitionFiles fails instead of orphaning an unreadable partition',
      () async {
    final telegram = _FailingPartitionTelegram();
    final service = MetadataPartitionService(telegram);
    final meta = _metadataWithFolderPartition('folder_c', 44);

    await expectLater(
      () => service.updatePartitionFiles(
        meta,
        'folder_c',
        [_ref('kept_file', 'folder_c')],
      ),
      throwsA(isA<StateError>()),
    );

    expect(telegram.uploadCalls, equals(0));
    expect(telegram.deletedMessageIds, isEmpty);
    expect(meta.folderPartitionsMap['folder_c'], equals(44));
  });
}
