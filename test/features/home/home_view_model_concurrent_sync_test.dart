/*
 * File: home_view_model_concurrent_sync_test.dart
 * Description: Regression test ensuring concurrent HomeCubit sync requests run only one remote synchronization.
 */

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/sync_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/features/home/presentation/screens/home/viewmodel/home_view_model.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FakeStorageRepository extends Fake implements StorageRepository {
  @override
  Future<String?> getUserEmail() async => 'user@example.com';

  @override
  List<FileRecord> getRecentFiles(int limit) => [];

  @override
  int getTotalFiles() => 0;

  @override
  double getTotalSizeMb() => 0.0;

  @override
  int getTotalShares() => 0;

  @override
  int getTotalCompletedDownloads() => 0;

  @override
  Future<AppMetadata> getAppMetadata() async => AppMetadata(
        owner: 'test',
        storageUsedMb: 0,
        totalFiles: 0,
        metadataMessageId: 0,
        folders: [],
        categories: {},
        lastSynced: DateTime(2026),
      );
}

class _GatedSyncService extends Fake implements SyncService {
  final Completer<void> gate = Completer<void>();
  int syncCalls = 0;

  @override
  Future<SyncResult> syncFromTelegram({
    void Function(double progress, String status)? onProgress,
    bool autoCleanOrphans = true,
  }) async {
    syncCalls++;
    await gate.future;
    return SyncResult(added: 0, removed: 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('concurrent HomeCubit sync calls run only one remote sync', () async {
    Connectivity.mockConnectionStatus = true;
    addTearDown(() => Connectivity.mockConnectionStatus = null);
    final syncService = _GatedSyncService();
    ServiceLocator.instance.setSyncServiceForTesting(syncService);
    ServiceLocator.instance
        .setStorageRepositoryForTesting(_FakeStorageRepository());
    final cubit = HomeCubit();

    final first = cubit.sync();
    final second = cubit.sync();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(
      syncService.syncCalls,
      equals(1),
      reason: 'a second sync request must not start while one is active',
    );

    syncService.gate.complete();
    await Future.wait([first, second]);
    expect(syncService.syncCalls, equals(1));
    expect(cubit.state.isSyncing, isFalse);

    await cubit.close();
    Connectivity.mockConnectionStatus = null;
  });
}
