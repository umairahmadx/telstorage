/*
 * File: backup_sources_view_model.dart
 * Description: State holder for the backup screen and settings card. Exposes
 * the uniform source list, per-source live status, aggregate summary, and the
 * backup run actions, so both UI surfaces read the same truth.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_scheduler.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/backup_health.dart';
import 'package:telstorage/core/services/backup_restore_service.dart';
import 'package:telstorage/core/services/backup_rules_service.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/power_state.dart';

/// Injectable probes keeping the view model testable off-device.
class BackupStatusProbes {
  /// Whether media access is currently granted (never prompts).
  final Future<bool> Function() permissionChecker;

  /// Whether the device has any network route.
  final Future<bool> Function() connectionChecker;

  /// Whether the current network is unmetered.
  final Future<bool> Function() unmeteredChecker;

  /// Whether the device is charging.
  final Future<bool> Function() chargingChecker;

  /// Production default for [permissionChecker].
  static Future<bool> defaultPermission() => DeviceMediaScanner.hasPermission();

  /// Production default for [connectionChecker].
  static Future<bool> defaultConnection() => Connectivity.hasConnection();

  /// Production default for [unmeteredChecker].
  static Future<bool> defaultUnmetered() => Connectivity.isUnmetered();

  /// Production default for [chargingChecker].
  static Future<bool> defaultCharging() => PowerState.isCharging();

  /// Constructs the probe bundle with production defaults.
  const BackupStatusProbes({
    this.permissionChecker = defaultPermission,
    this.connectionChecker = defaultConnection,
    this.unmeteredChecker = defaultUnmetered,
    this.chargingChecker = defaultCharging,
  });
}

/// View model for the auto-backup source list.
///
/// Owns no state copies: the Hive box is the source of truth, and every
/// listener rebuilds from it. The view model adds the derived layer — live
/// eligibility labels per source and an aggregate summary for the Settings
/// card.
class BackupSourcesViewModel extends ChangeNotifier {
  /// Source lifecycle owner (creation, deletion, mutation, seeding).
  final BackupRulesService rules;

  /// Injectable status probes (permission, network, charging).
  final BackupStatusProbes probes;

  /// Scheduler executing manual and scheduled runs.
  final AutoBackupScheduler scheduler;

  /// Constructs the view model and subscribes to box changes.
  BackupSourcesViewModel({
    BackupRulesService? rulesService,
    Box<BackupRule>? rulesBox,
    this.probes = const BackupStatusProbes(),
    AutoBackupScheduler? scheduler,
  })  : rules = rulesService ?? BackupRulesService(rulesBox: rulesBox),
        scheduler = scheduler ?? AutoBackupScheduler.instance {
    _rulesBox = rulesBox ?? _openRulesBox();
    _boxListenable = _rulesBox?.listenable();
    _boxListenable?.addListener(_onBoxChanged);
    _ledgerBox = _openLedgerBox();
    this.scheduler.runProgress.addListener(_onRunProgress);
    unawaited(rules.seedDefaultSources());
  }

  /// Box backing the source list; null when Hive is not open yet.
  Box<BackupRule>? _rulesBox;

  /// Ledger box, read-only here for the health aggregate.
  Box<BackupLedgerEntry>? _ledgerBox;

  /// Stable listenable so detaching works despite lazy wrappers.
  ValueListenable<Box<BackupRule>>? _boxListenable;

  /// Re-raises box changes to widget listeners.
  void _onBoxChanged() => notifyListeners();

  /// Re-raises scheduler progress to widget listeners.
  void _onRunProgress() => notifyListeners();

  /// Opens the backup rules box when available.
  Box<BackupRule>? _openRulesBox() {
    try {
      return Hive.isBoxOpen(AppConstants.backupRulesBox)
          ? Hive.box<BackupRule>(AppConstants.backupRulesBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Opens the ledger box when available.
  Box<BackupLedgerEntry>? _openLedgerBox() {
    try {
      return Hive.isBoxOpen(AppConstants.backupLedgerBox)
          ? Hive.box<BackupLedgerEntry>(AppConstants.backupLedgerBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Every source, Camera included, ordered by creation.
  List<BackupRule> get sources {
    final box = _rulesBox;
    if (box == null) return const [];
    final list = box.values.toList()
      ..sort((a, b) {
        final at = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return at.compareTo(bt);
      });
    return list;
  }

  /// Whether any source is enabled.
  bool get anyEnabled => sources.any((rule) => rule.enabled);

  /// Number of enabled sources.
  int get enabledCount => sources.where((rule) => rule.enabled).length;

  /// Live progress of an active run, or null.
  BackupRunProgress? get runProgress => scheduler.runProgress.value;

  /// Whether a run is executing right now.
  bool get isRunInProgress => scheduler.isRunInProgress;

  /// Enabled sources still requiring a one-time backfill.
  bool get backfillPending =>
      sources.any((rule) => rule.enabled && !rule.backfillDone);

  /// Per-source health aggregate (ledger counts, size, last run, skips).
  BackupHealth healthFor(BackupRule rule) {
    final ledger = <BackupLedgerEntry>[];
    try {
      if (_ledgerBox != null) ledger.addAll(_ledgerBox!.values);
    } catch (_) {}
    return backupHealthSummary(
      rule: rule,
      ledger: ledger,
      allFiles: _allFiles(),
    );
  }

  /// Cached file records from the local index, empty when unavailable.
  List<FileRecord> _allFiles() {
    try {
      final hive = HiveService.instance;
      return hive.allFiles;
    } catch (_) {
      return const [];
    }
  }

  /// Plans a restore of [rule]'s backup tree, or null when nothing is backed up.
  ///
  /// Returns the plan so the UI can show the count/size before confirming.
  BackupRestorePlan? planRestoreFor(BackupRule rule) {
    final List<FolderRecord> folders;
    final List<FileRecord> files;
    try {
      final hive = HiveService.instance;
      folders = hive.allFolders;
      files = hive.allFiles;
    } catch (_) {
      return null;
    }
    final sourceId = resolveBackupSourceFolder(rule: rule, allFolders: folders);
    if (sourceId == null) return null;
    return planBackupRestore(
      sourceFolderId: sourceId,
      allFolders: folders,
      allFiles: files,
    );
  }

  /// Enqueues a restore of [rule]'s tree through the app download queue.
  ///
  /// The queue wiring lives in [restoreBackupSourceViaQueue] (core), so this
  /// view model never reaches the service locator directly.
  Future<Result<BackupRestoreSummary>> restoreSource(
    BackupRule rule, {
    required DownloadConflictPolicy policy,
  }) async {
    final online = await probes.connectionChecker();
    return restoreBackupSourceViaQueue(
      rule: rule,
      online: online,
      policy: policy,
    );
  }

  /// Label for the single manual action.
  String get manualActionLabel =>
      backfillPending ? 'Back up existing media' : 'Back up now';

  /// Computes the live status line for [rule].
  ///
  /// Uses the same precedence as the scheduler's eligibility check. The
  /// aggregate card shows the first blocking reason across enabled sources,
  /// which is why this is public.
  Future<String> statusFor(BackupRule rule) async {
    if (!rule.enabled) {
      return const BackupEligibility(BackupBlockReason.disabled).label;
    }
    try {
      final progress = runProgress;
      if (progress != null) return progress.label;
      if (isRunInProgress) return 'Backing up…';
      // Permission precedes network, mirroring the engine's gate precedence.
      final now = DateTime.now();
      final permission = rule.isDirectory || await probes.permissionChecker();
      final baseEligibility = evaluateEligibility(
        rule: rule,
        now: now,
        unmetered: true,
        charging: true,
        permissionGranted: permission,
      );
      if (!baseEligibility.isEligible &&
          baseEligibility.reason == BackupBlockReason.permissionDenied) {
        return baseEligibility.label;
      }
      final connected = await probes.connectionChecker();
      if (!connected) return 'Waiting for network';
      if (rule.lastResult == 'failed' || rule.lastResult == 'error') {
        return 'Last run failed';
      }
      if (!baseEligibility.isEligible) return baseEligibility.label;
      final unmetered = rule.wifiOnly ? await probes.unmeteredChecker() : true;
      final charging =
          rule.chargingOnly ? await probes.chargingChecker() : true;
      final eligibility = evaluateEligibility(
        rule: rule,
        now: now,
        unmetered: unmetered,
        charging: charging,
        permissionGranted: permission,
      );
      if (!eligibility.isEligible) return eligibility.label;
      if (rule.lastResult == 'partial') {
        return 'Last run: completed with errors';
      }
      if (rule.lastResult == 'completed') {
        return 'Last run: ${rule.lastUploadedCount} item(s) backed up';
      }
      return eligibility.label;
    } catch (_) {
      return 'Status unavailable';
    }
  }

  /// Aggregate Settings-card status: enabled count plus first blocking reason.
  Future<String> aggregateStatus() async {
    final all = sources;
    if (all.isEmpty) return 'No sources';
    final enabled = all.where((rule) => rule.enabled).toList();
    if (enabled.isEmpty) return 'Off';
    final progress = runProgress;
    if (progress != null) return progress.label;
    if (isRunInProgress) return 'Backing up…';
    for (final rule in enabled) {
      final label = await statusFor(rule);
      // Surface a failed run ahead of any generic eligibility label.
      if (label == 'Last run failed') return label;
      if (label != 'Ready' && !label.startsWith('Last run')) {
        return label;
      }
    }
    return enabledCount == 1
        ? '1 source on · Ready'
        : '$enabledCount sources on · Ready';
  }

  /// Runs the manual backup action (window/Wi-Fi/charging bypassed).
  Future<BackupRunOutcome> backUpNow() => scheduler.consumeDueFlag(
        manual: true,
        backfill: backfillPending,
      );

  /// Enables or disables every source.
  Future<void> setAllEnabled(bool enabled) => rules.setAllEnabled(enabled);

  @override
  void dispose() {
    _boxListenable?.removeListener(_onBoxChanged);
    scheduler.runProgress.removeListener(_onRunProgress);
    super.dispose();
  }
}
