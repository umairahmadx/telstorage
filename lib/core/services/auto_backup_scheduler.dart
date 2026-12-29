/*
 * File: auto_backup_scheduler.dart
 * Description: Auto-backup scheduler bridging periodic WorkManager checks,
 * Android foreground background runs, and the foreground UploadBloc pipeline.
 */

import 'package:hive/hive.dart';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:workmanager/workmanager.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_outcome_merge.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/backup_run_lease.dart';
import 'package:telstorage/core/services/backup_rule_persistence.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';

part 'auto_backup_scheduler_run.dart';

/// Schedules and runs camera-album auto-backup runs.
///
/// The periodic due-check ([checkDueInBackground]) is Hive-only. On Android it
/// schedules a foreground one-off worker that runs the upload pipeline in the
/// background isolate; foreground app startup/resume and the manual button
/// continue to use [consumeDueFlag].
class AutoBackupScheduler {
  /// Workmanager unique name for the 15-minute periodic due-check.
  static const String periodicTaskName = 'telstorage.autoBackupCheck';

  /// Workmanager unique name for a foreground background-upload pass.
  static const String backgroundRunTaskName = 'telstorage.autoBackupRun';

  /// Deterministic id prefix for backup upload tasks (A10).
  static const String taskIdPrefix = 'backup:';

  /// Production singleton wired in ServiceLocator.
  static final AutoBackupScheduler instance = AutoBackupScheduler();

  /// Whether a backup execution is currently running.
  bool get isRunInProgress => _runInProgress;

  final ValueNotifier<BackupRunProgress?> _runProgress =
      ValueNotifier<BackupRunProgress?>(null);

  /// Live progress of the current run; null when no run is active.
  ValueListenable<BackupRunProgress?> get runProgress => _runProgress;

  /// Visible for unit tests to simulate in-progress runs.
  @visibleForTesting
  set runInProgressForTesting(bool value) => _runInProgress = value;

  final AutoBackupService _service;
  final Box<BackupRule>? _rulesBox;
  final Box<bool>? _stateBox;
  final Box<String>? _leaseBox;
  UploadBloc? _bloc;
  final BackupScheduleAction _registerTask;
  final BackupScheduleAction _cancelTask;
  final BackupPathResolver _resolvePath;
  final BackupNotifier _notify;
  final UnmeteredProvider _isUnmetered;
  final Duration _pollInterval;
  final Duration _watchTimeout;
  bool _runInProgress = false;

  /// Constructs AutoBackupScheduler with injectable seams for tests.
  AutoBackupScheduler({
    AutoBackupService? service,
    Box<BackupRule>? rulesBox,
    Box<bool>? stateBox,
    Box<String>? leaseBox,
    UploadBloc? uploadBloc,
    BackupScheduleAction? registerTask,
    BackupScheduleAction? cancelTask,
    BackupPathResolver? resolvePath,
    BackupNotifier? notify,
    UnmeteredProvider? isUnmetered,
    Duration pollInterval = const Duration(seconds: 2),
    Duration watchTimeout = const Duration(minutes: 30),
  })  : _service = service ?? AutoBackupService(),
        _rulesBox = rulesBox,
        _stateBox = stateBox,
        _leaseBox = leaseBox,
        _bloc = uploadBloc,
        _registerTask = registerTask ?? _defaultRegister,
        _cancelTask = cancelTask ?? _defaultCancel,
        _resolvePath = resolvePath ?? _defaultResolve,
        _notify = notify ?? _defaultNotify,
        _isUnmetered = isUnmetered ?? Connectivity.isUnmetered,
        _pollInterval = pollInterval,
        _watchTimeout = watchTimeout;

  /// Resolves the rules box (opened in main.dart).
  Box<BackupRule> get _rules =>
      _rulesBox ?? Hive.box<BackupRule>(AppConstants.backupRulesBox);

  /// Resolves the scheduler state box (opened in main.dart).
  Box<bool> get _state =>
      _stateBox ?? Hive.box<bool>(AppConstants.autoBackupStateBox);

  /// Resolves the cross-isolate run lease (F6), or null when unavailable.
  ///
  /// Used to stop the app and the WorkManager worker running a backup at the
  /// same time. Null in unit tests that do not open the lease box.
  BackupRunLease? get runLease {
    final box = _leaseBox ??
        (Hive.isBoxOpen(AppConstants.backupRunLeaseBox)
            ? Hive.box<String>(AppConstants.backupRunLeaseBox)
            : null);
    return box == null ? null : BackupRunLease(box);
  }

  /// Attaches the UploadBloc pipeline (the bloc lives in the widget tree).
  void attachUploadBloc(UploadBloc bloc) => _bloc = bloc;

  /// Supplies the fully configured foreground service after account services
  /// are initialized. The Workmanager isolate uses its own Hive-only instance.
  void configureService(AutoBackupService service) {
    // The production singleton is attached before scheduled/manual runs.
    // Test schedulers may continue using their constructor-injected service.
    if (identical(this, instance)) _configuredService = service;
  }

  AutoBackupService? _configuredService;
  AutoBackupService get _activeService => _configuredService ?? _service;

  /// The service currently selected by this scheduler.
  @visibleForTesting
  AutoBackupService get activeServiceForTesting => _activeService;

  /// Whether an UploadBloc pipeline is attached.
  bool get hasUploadBloc => _bloc != null;

  /// Registers the 15-minute Workmanager periodic due-check.
  Future<void> registerPeriodic() async {
    await _registerTask(periodicTaskName);
  }

  /// Schedules one foreground worker after the due-check arms backup work.
  Future<void> scheduleBackgroundRun() async {
    await _registerTask(backgroundRunTaskName);
  }

  /// Cancels the periodic task and clears the due flag (A12 logout teardown).
  Future<void> teardown() async {
    await _cancelTask(periodicTaskName);
    if (_rulesBox == null && _stateBox == null) {
      await _defaultCancel(backgroundRunTaskName);
    }
    try {
      if (_state.isOpen) await _state.put(AppConstants.autoBackupDueKey, false);
    } catch (_) {}
  }

  /// Isolate-safe due-check: Hive-only, never touches Telegram/photo_manager.
  ///
  /// Arms the due flag when any enabled rule is inside its window and (for
  /// wifiOnly rules) on an unmetered network. Permission is intentionally
  /// NOT checked here (F2) — the foreground run gates on it. Returns whether
  /// the flag was armed. Never clears an already-armed flag, so a closing
  /// window cannot drop a pending backup.
  Future<bool> checkDueInBackground({DateTime? now}) async {
    try {
      final at = now ?? DateTime.now();
      for (final rule in _rules.values) {
        if (!rule.enabled) continue;
        if (!rule.isInWindow(at)) continue;
        if (rule.wifiOnly && !await _isUnmetered()) continue;
        await _state.put(AppConstants.autoBackupDueKey, true);
        return true;
      }
      return false;
    } catch (e) {
      AppLogger.w('Backup due-check failed: $e', tag: 'AutoBackupScheduler');
      return false;
    }
  }

  /// Whether an active (non-terminal) transfer already covers [taskId] (A10).
  bool _isActive(String taskId) {
    for (final task in TransferQueueService.instance.activeTasks) {
      if (task.id == taskId) return true;
    }
    return false;
  }

  /// Looks up a task in the transfer queue by id.
  TransferTask? _findTask(String taskId) {
    for (final task in TransferQueueService.instance.tasks) {
      if (task.id == taskId) return task;
    }
    return null;
  }

  /// Default Workmanager registration for periodic checks and foreground runs.
  ///
  /// Android uses its native WorkManager task types (a 15-minute periodic
  /// due-check and a foreground one-off worker). iOS has no periodic worker and
  /// cannot run a multi-minute upload in a one-off background task, so both
  /// entry points map to a [BGProcessingTask] (`registerProcessingTask`): a
  /// long-running task iOS schedules while the device is idle/charging.
  static Future<void> _defaultRegister(String uniqueName) {
    if (!PlatformSupport.supportsBackgroundTasks) {
      return Future<void>.value();
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return _registerIosProcessing(uniqueName);
    }
    if (uniqueName == backgroundRunTaskName) {
      return _platform.registerOneOffTask(
        uniqueName,
        uniqueName,
        existingWorkPolicy: ExistingWorkPolicy.keep,
        constraints: Constraints(networkType: NetworkType.connected),
        foregroundServiceConfig: ForegroundServiceConfig(
          notificationTitle: 'TelStorage backup',
          notificationText: 'Backing up your media…',
          notificationChannelId: 'telstorage_backup_worker',
          notificationChannelName: 'Background backup',
          notificationId: 1901,
          foregroundServiceType: ForegroundServiceType.dataSync,
        ),
      );
    }
    return _platform.registerPeriodicTask(
      uniqueName,
      uniqueName,
      frequency: const Duration(minutes: 15),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }

  /// The resolved Workmanager platform implementation.
  ///
  /// Never use the `Workmanager()` factory here: its constructor re-selects a
  /// platform from the *host* OS, so on a Linux CI runner (or a desktop build)
  /// it installs [WorkmanagerLinux] and routes iOS/Android registrations to an
  /// implementation that throws. `WorkmanagerPlatform.instance` is the same
  /// object the factory would forward to on a real device, but lets the target
  /// platform (and tests) determine the implementation.
  static WorkmanagerPlatform get _platform => WorkmanagerPlatform.instance;

  /// iOS: submit a [BGProcessingTask] for the given entry point.
  ///
  /// iOS requires a fresh `submit` for every occurrence and delivers at most
  /// one task at a time, so the due-check asks for a run in 15 minutes and the
  /// run itself asks to start as soon as constraints allow. Both require a
  /// network connection; the run additionally requests external power so a
  /// large upload is not interrupted mid-way.
  static Future<void> _registerIosProcessing(String uniqueName) {
    final isRun = uniqueName == backgroundRunTaskName;
    return _platform.registerProcessingTask(
      uniqueName,
      uniqueName,
      initialDelay: isRun ? Duration.zero : const Duration(minutes: 15),
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresCharging: isRun,
      ),
    );
  }

  /// Re-arms the iOS background schedule.
  ///
  /// A `BGProcessingTask` is consumed when iOS delivers it, so the app must
  /// submit a new request on every launch and resume or the schedule silently
  /// dies. A no-op on Android, which keeps its own periodic registration.
  Future<void> scheduleIosRefresh() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    await _registerTask(periodicTaskName);
  }

  /// Default Workmanager cancellation.
  static Future<void> _defaultCancel(String uniqueName) {
    if (!PlatformSupport.supportsBackgroundTasks) {
      return Future<void>.value();
    }
    return _platform.cancelByUniqueName(uniqueName);
  }

  /// Default path resolver: directly checks preserved metadata path on disk,
  /// then falls back to photo_manager AssetEntity resolution.
  static Future<({String path, bool isTemporary})?> _defaultResolve(
    BackupAsset asset,
  ) async {
    if (!PlatformSupport.supportsDeviceMediaLibrary) return null;
    try {
      final fast = DeviceMediaScanner.resolveFastDirectPath(
        relativePath: asset.relativePath,
        title: asset.title,
      );
      if (fast != null) return fast;

      final entity = await AssetEntity.fromId(asset.assetId);
      if (entity == null) return null;
      final resolved = await DeviceMediaScanner.resolveUploadPath(entity);
      return (path: resolved.$1, isTemporary: resolved.$2);
    } catch (e) {
      AppLogger.w(
        'Backup path resolve failed ${asset.assetId}: $e',
        tag: 'AutoBackupScheduler',
      );
      return null;
    }
  }

  /// Default summary notifier via the app NotificationService.
  static Future<void> _defaultNotify(String title, String body) async {
    await NotificationService.instance.showCompletionNotification(
      title: title,
      body: body,
      payload: 'auto_backup',
    );
  }
}
