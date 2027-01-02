/*
 * File: service_locator_test.dart
 * Description: Unit test validating ServiceLocator singleton registration and access.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_sync_coordinator.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/sync_queue_service.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';

class _FakeHiveService extends Fake implements HiveService {
  bool cleared = false;

  @override
  Future<void> clearAll() async {
    cleared = true;
  }
}

class _FakeSyncQueueService extends Fake implements SyncQueueService {
  int disposeCalls = 0;

  @override
  void dispose() {
    disposeCalls++;
  }
}

class _FakeMetadataSyncCoordinator extends Fake
    implements MetadataSyncCoordinator {
  int disposeCalls = 0;

  @override
  void dispose() {
    disposeCalls++;
  }
}

class _FakeThumbnailRepository extends Fake implements ThumbnailRepository {
  int clearForCacheResetCalls = 0;

  @override
  void clearForCacheReset() {
    clearForCacheResetCalls++;
  }
}

void main() {
  group('ServiceLocator Tests', () {
    test('ServiceLocator provides singleton instance', () {
      final instance1 = ServiceLocator.instance;
      final instance2 = ServiceLocator.instance;

      expect(identical(instance1, instance2), isTrue);
    });

    test('ServiceLocator exposes static and always-available services', () {
      final locator = ServiceLocator.instance;
      expect(locator.navigation, isNotNull);
      expect(locator.transferQueue, isNotNull);
      expect(locator.cacheManager, isNotNull);
      expect(locator.isInitialized, isFalse);
    });

    test('reset before initialization completes without throwing', () async {
      final locator = ServiceLocator.instance;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TransferQueueService.instance.clearAll();
      });
      expect(locator.isInitialized, isFalse);

      await expectLater(locator.reset(), completes);
      expect(locator.isInitialized, isFalse);
    });

    test('reset stops old-session timers and cancels in-flight thumbnails',
        () async {
      final locator = ServiceLocator.instance;
      final hive = _FakeHiveService();
      final syncQueue = _FakeSyncQueueService();
      final coordinator = _FakeMetadataSyncCoordinator();
      final thumbnails = _FakeThumbnailRepository();
      locator.setHiveForTesting(hive);
      locator.setSyncQueueForTesting(syncQueue);
      locator.setMetadataSyncCoordinatorForTesting(coordinator);
      locator.setThumbnailRepositoryForTesting(thumbnails);
      locator.setInitializedForTesting(true);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TransferQueueService.instance.clearAll();
      });
      TransferQueueService.instance.addTask(TransferTask(
        id: 'active_during_logout',
        name: 'upload.bin',
        type: TransferType.upload,
        sizeMb: 1,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ));

      await locator.reset();

      expect(syncQueue.disposeCalls, equals(1));
      expect(coordinator.disposeCalls, equals(1));
      expect(thumbnails.clearForCacheResetCalls, equals(1));
      expect(hive.cleared, isTrue);
      expect(locator.isInitialized, isFalse);
      expect(
        TransferQueueService.instance.isCancelled('active_during_logout'),
        isTrue,
        reason: 'logout reset must cancel transfers left in flight',
      );
      // A second reset after logout must not touch late-initialized services.
      await expectLater(locator.reset(), completes);
      expect(locator.isInitialized, isFalse);
    });
  });
}
