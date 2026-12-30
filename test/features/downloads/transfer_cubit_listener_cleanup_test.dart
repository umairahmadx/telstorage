/*
 * File: transfer_cubit_listener_cleanup_test.dart
 * Description: Regression test ensuring TransferCubit removes the exact Hive listenable instances it subscribed to on close.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/download_queue_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/viewmodel/downloads_view_model.dart';

class _FakeBoxListenable<T> implements ValueListenable<Box<T>> {
  final List<VoidCallback> listeners = [];

  @override
  void addListener(VoidCallback listener) => listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => listeners.remove(listener);

  @override
  Box<T> get value => throw UnimplementedError();
}

class _ListenableSource<T> {
  final List<_FakeBoxListenable<T>> _wrappers = [];

  ValueListenable<Box<T>> listenable() {
    final wrapper = _FakeBoxListenable<T>();
    _wrappers.add(wrapper);
    return wrapper;
  }

  void notify() {
    for (final wrapper in _wrappers.toList()) {
      for (final listener in wrapper.listeners.toList()) {
        listener();
      }
    }
  }
}

class _TrackingDownloadQueue extends Fake implements DownloadQueueService {
  final downloads = _ListenableSource<DownloadJob>();
  int allJobsReads = 0;

  @override
  ValueListenable<Box<DownloadJob>> get listenable => downloads.listenable();

  @override
  List<DownloadJob> get allJobs {
    allJobsReads++;
    return const [];
  }
}

class _TrackingWebShareQueue extends Fake implements WebShareQueueService {
  final shares = _ListenableSource<dynamic>();
  int shareReads = 0;

  @override
  ValueListenable<Box<dynamic>> get listenable => shares.listenable();

  @override
  List<WebShareJob> get activeCompleteShares {
    shareReads++;
    return const [];
  }
}

class _TrackingHiveService extends Fake implements HiveService {
  final files = _ListenableSource<FileRecord>();
  int recentFileReads = 0;

  @override
  ValueListenable<Box<FileRecord>> get filesListenable => files.listenable();

  @override
  List<FileRecord> recentFiles(int n) {
    recentFileReads++;
    return const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('TransferCubit detaches box listeners after close', () async {
    final downloadQueue = _TrackingDownloadQueue();
    final webShareQueue = _TrackingWebShareQueue();
    final hive = _TrackingHiveService();
    ServiceLocator.instance
      ..setInitializedForTesting(true)
      ..setDownloadQueueForTesting(downloadQueue)
      ..setWebShareQueueForTesting(webShareQueue)
      ..setHiveForTesting(hive);
    addTearDown(() {
      ServiceLocator.instance.setInitializedForTesting(false);
    });

    final cubit = TransferCubit();
    await cubit.initialize();
    downloadQueue.allJobsReads = 0;
    webShareQueue.shareReads = 0;
    hive.recentFileReads = 0;

    downloadQueue.downloads.notify();
    webShareQueue.shares.notify();
    hive.files.notify();
    expect(downloadQueue.allJobsReads, equals(1));
    expect(webShareQueue.shareReads, equals(1));
    expect(hive.recentFileReads, equals(1));

    await cubit.close();
    downloadQueue.allJobsReads = 0;
    webShareQueue.shareReads = 0;
    hive.recentFileReads = 0;

    downloadQueue.downloads.notify();
    webShareQueue.shares.notify();
    hive.files.notify();
    expect(downloadQueue.allJobsReads, isZero);
    expect(webShareQueue.shareReads, isZero);
    expect(hive.recentFileReads, isZero);
  });
}
