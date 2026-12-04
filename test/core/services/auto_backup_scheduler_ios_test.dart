/*
 * File: auto_backup_scheduler_ios_test.dart
 * Description: RED/GREEN tests asserting that auto-backup scheduling selects
 * the correct platform task type — BGProcessingTask on iOS and the existing
 * periodic/one-off WorkManager tasks on Android — and re-arms on resume.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/auto_backup_scheduler.dart';
import 'package:workmanager/workmanager.dart';

/// Records which Workmanager registration method a platform branch used.
class _RecordingPlatform extends WorkmanagerPlatform {
  final List<String> calls = <String>[];
  String? lastProcessingName;
  Duration? lastProcessingDelay;
  String? lastPeriodicName;
  String? lastOneOffName;

  @override
  Future<void> initialize(Function callbackDispatcher,
      {bool isInDebugMode = false}) async {
    calls.add('initialize');
  }

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    calls.add('periodic');
    lastPeriodicName = uniqueName;
  }

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
    ForegroundServiceConfig? foregroundServiceConfig,
    bool expedited = false,
  }) async {
    calls.add('oneoff');
    lastOneOffName = uniqueName;
  }

  @override
  Future<void> registerProcessingTask(
    String uniqueName,
    String taskName, {
    Duration? initialDelay,
    Map<String, dynamic>? inputData,
    Constraints? constraints,
  }) async {
    calls.add('processing');
    lastProcessingName = uniqueName;
    lastProcessingDelay = initialDelay;
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    calls.add('cancel:$uniqueName');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingPlatform platform;

  setUp(() {
    platform = _RecordingPlatform();
    WorkmanagerPlatform.instance = platform;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  /// Builds a scheduler whose Workmanager registration runs on the injected
  /// platform (the production defaults, no seams).
  AutoBackupScheduler buildScheduler() => AutoBackupScheduler(
        isUnmetered: () async => true,
      );

  group('platform task selection', () {
    test('iOS registers a BGProcessingTask for periodic and run', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      await buildScheduler().registerPeriodic();
      await buildScheduler().scheduleBackgroundRun();

      expect(platform.calls, containsAll(<String>['processing', 'processing']));
      expect(platform.lastProcessingName,
          equals(AutoBackupScheduler.backgroundRunTaskName));
      expect(platform.calls, isNot(contains('periodic')));
      expect(platform.calls, isNot(contains('oneoff')));
    });

    test('iOS periodic registration carries a 15-minute earliest delay',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      await buildScheduler().registerPeriodic();

      expect(platform.lastProcessingDelay,
          equals(const Duration(minutes: 15)));
    });

    test('Android keeps periodic + one-off registration', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      await buildScheduler().registerPeriodic();
      await buildScheduler().scheduleBackgroundRun();

      expect(platform.lastPeriodicName,
          equals(AutoBackupScheduler.periodicTaskName));
      expect(platform.lastOneOffName,
          equals(AutoBackupScheduler.backgroundRunTaskName));
      expect(platform.calls, isNot(contains('processing')));
    });
  });
}
