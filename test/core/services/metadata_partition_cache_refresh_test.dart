/*
 * File: metadata_partition_cache_refresh_test.dart
 * Description: Regression tests ensuring stale cached folder partitions are refreshed against the cloud message id.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/folder_partition.dart';
import 'package:telstorage/core/services/lru_folder_cache_service.dart';
import 'package:telstorage/core/services/metadata_partition_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _FakePartitionTelegram extends TelegramService {
  final Map<String, Uint8List> files;
  final List<Uint8List> uploaded = [];
  int nextMessageId = 500;

  _FakePartitionTelegram(this.files);

  @override
  Future<String> getFileIdOfMessage(int messageId) async => 'file_$messageId';

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async =>
      files[fileId]!;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploaded.add(bytes);
    final id = nextMessageId++;
    return {'message_id': id, 'file_id': 'uploaded_$id'};
  }

  @override
  Future<void> deleteMessage(int messageId) async {}
}

FileRef _ref(String id) => FileRef(
      fileId: id,
      metaFileId: 'meta_$id',
      name: '$id.txt',
      folderId: 'folder-1',
    );

Uint8List _partitionBytes(List<FileRef> files) => Uint8List.fromList(
      utf8.encode(jsonEncode({
        'folder_id': 'folder-1',
        'files': files.map((ref) => ref.toJson()).toList(),
      })),
    );

AppMetadata _meta(int partitionMessageId) => AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 0,
      totalFiles: 0,
      metadataMessageId: 1,
      folders: [],
      folderPartitionsMap: {'folder-1': partitionMessageId},
      categories: {},
      lastSynced: DateTime(2026),
    );

void main() {
  setUp(() => LruFolderCacheService.instance.clear());
  tearDown(() => LruFolderCacheService.instance.clear());

  test('fetches the new partition when the cached message id is stale',
      () async {
    final cached = _ref('cached');
    final remote = _ref('remote');
    LruFolderCacheService.instance.put(
      'folder-1',
      FolderPartition(
        folderId: 'folder-1',
        messageId: 100,
        files: [cached],
      ),
    );
    final telegram = _FakePartitionTelegram({
      'file_200': _partitionBytes([remote]),
    });
    final service = MetadataPartitionService(telegram);

    final result = await service.fetchFolderPartition(
      'folder-1',
      () async => _meta(200),
    );

    expect(result, isNotNull);
    expect(result!.messageId, equals(200));
    expect(result.files.map((ref) => ref.fileId), equals(['remote']));
  });

  test('saves against the new cloud partition when the cache is stale',
      () async {
    final stale = _ref('stale');
    final remote = _ref('remote');
    LruFolderCacheService.instance.put(
      'folder-1',
      FolderPartition(
        folderId: 'folder-1',
        messageId: 100,
        files: [stale],
      ),
    );
    final telegram = _FakePartitionTelegram({
      'file_200': _partitionBytes([remote]),
    });
    final service = MetadataPartitionService(telegram);
    final meta = _meta(200);

    await service.saveFileRefsToPartition(meta, 'folder-1', [_ref('added')]);

    final uploaded = jsonDecode(utf8.decode(telegram.uploaded.single))
        as Map<String, dynamic>;
    final ids = (uploaded['files'] as List)
        .map((file) => (file as Map)['file_id'])
        .toSet();
    expect(ids, equals({'remote', 'added'}));
    expect(meta.folderPartitionsMap['folder-1'], equals(500));
  });
}
