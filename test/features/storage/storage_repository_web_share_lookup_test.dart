/*
 * File: storage_repository_web_share_lookup_test.dart
 * Description: Regression tests for StorageRepository web share lookup excluding expired links.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FakeHive extends Fake implements HiveService {}

class _FakeFileManager extends Fake implements FileManagerService {}

class _FakeMetadata extends Fake implements MetadataService {}

class _FakeDownloadService extends Fake implements DownloadServiceContract {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('getWebShareJob ignores expired completed share links', () async {
    final tempDir = await Directory.systemTemp.createTemp('share_lookup_');
    Hive.init(tempDir.path);
    final boxName = 'share_lookup_${DateTime.now().microsecondsSinceEpoch}';
    final box = await Hive.openBox(boxName);
    try {
      final expired = WebShareJob(
        fileId: 'expired_file',
        name: 'old.jpg',
        mimeType: 'image/jpeg',
        sizeMb: 1.0,
        status: 'completed',
        progress: 1.0,
        shareUrl: 'https://storage.to/v/expired-link',
        completedAt: DateTime.now().subtract(const Duration(days: 5)),
        expiryDays: 2,
        addedAt: DateTime.now().subtract(const Duration(days: 6)),
      );
      final active = WebShareJob(
        fileId: 'active_file',
        name: 'new.jpg',
        mimeType: 'image/jpeg',
        sizeMb: 1.0,
        status: 'completed',
        progress: 1.0,
        shareUrl: 'https://storage.to/v/active-link',
        completedAt: DateTime.now(),
        expiryDays: 7,
        addedAt: DateTime.now(),
      );
      await box.put(expired.fileId, expired.toMap());
      await box.put(active.fileId, active.toMap());

      final queue = WebShareQueueService(_FakeDownloadService(), boxName);
      ServiceLocator.instance.setWebShareQueueForTesting(queue);

      final repo = StorageRepository(
        _FakeHive(),
        _FakeFileManager(),
        _FakeMetadata(),
      );

      expect(repo.getWebShareJob(expired.fileId), isNull);
      expect(
        repo.getWebShareJob(active.fileId)?.shareUrl,
        equals('https://storage.to/v/active-link'),
      );
    } finally {
      ServiceLocator.instance.setInitializedForTesting(false);
      await box.close();
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    }
  });
}
