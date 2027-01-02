/*
 * File: metadata_service_remove_category_test.dart
 * Description: Regression test ensuring removeFile tolerates metadata category maps missing the removed file's MIME category.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/services/lru_folder_cache_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _InMemoryMetadataService extends MetadataService {
  AppMetadata current;
  AppMetadata? updated;

  _InMemoryMetadataService(this.current) : super(TelegramService());

  @override
  Future<AppMetadata> fetch() async => current;

  @override
  Future<void> update(AppMetadata meta) async {
    updated = meta;
    current = meta;
  }
}

void main() {
  setUp(() {
    LruFolderCacheService.instance.clear();
  });

  test('removeFile skips missing category stats without throwing', () async {
    final meta = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 4,
      totalFiles: 2,
      metadataMessageId: 10,
      folders: <Folder>[],
      folderPartitionsMap: <String, int>{},
      recentFiles: <FileRef>[],
      categories: {
        'images': CategoryStat(count: 1, sizeMb: 3),
      },
      lastSynced: DateTime(2026),
    );
    final service = _InMemoryMetadataService(meta);

    await service.removeFile(meta, 'audio_file', 2, 'audio/mpeg');

    expect(service.updated, isNotNull);
    expect(service.updated!.totalFiles, equals(1));
    expect(service.updated!.storageUsedMb, equals(2));
    expect(service.updated!.categories.containsKey('audio'), isFalse);
    expect(service.updated!.categories['images']!.count, equals(1));
  });

  test('removeFile decrements existing category stats', () async {
    final meta = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 5,
      totalFiles: 1,
      metadataMessageId: 10,
      folders: <Folder>[],
      folderPartitionsMap: <String, int>{},
      recentFiles: <FileRef>[],
      categories: {
        'audio': CategoryStat(count: 1, sizeMb: 5),
      },
      lastSynced: DateTime(2026),
    );
    final service = _InMemoryMetadataService(meta);

    await service.removeFile(meta, 'audio_file', 5, 'audio/mpeg');

    expect(service.updated!.categories['audio']!.count, equals(0));
    expect(service.updated!.categories['audio']!.sizeMb, equals(0));
  });
}
