/*
 * File: main.dart
 * Description: Entry point for TelStorage initializing WorkManager, Hive boxes, adapters, and environment variables.
 */

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:media_kit/media_kit.dart';
import 'package:workmanager/workmanager.dart';

import 'app.dart';
import 'core/constants/app_constants.dart';
import 'core/errors/error_capture.dart';
import 'core/models/backup_ledger_entry.dart';
import 'core/models/backup_rule.dart';
import 'core/models/download_job.dart';
import 'core/models/file_record.dart';
import 'core/models/folder_record.dart';
import 'core/models/pending_action.dart';
import 'core/services/app_cache_manager.dart';
import 'core/services/auto_backup_scheduler.dart';
import 'core/services/auto_backup_background_runner.dart';
import 'core/services/error_log_service.dart';
import 'core/services/hive_service.dart';
import 'core/services/theme_service.dart';
import 'core/services/auto_backup_types.dart';
import 'core/utils/app_logger.dart';
import 'core/utils/platform_support.dart';
import 'features/upload/presentation/viewmodels/incoming_share_service.dart';

/// Top-level callback dispatcher for Workmanager background sync and backup.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    // Capture uncaught errors from the background isolate in the same
    // diagnostics log the app reads, tagged so they are identifiable.
    ErrorLogService.instance.isolateLabel = 'workmanager';
    ErrorCapture.install(tag: 'BackgroundTask');
    try {
      WidgetsFlutterBinding.ensureInitialized();
      debugPrint("WorkManager: background sync task triggered: $task");

      // Re-initialize Hive in the background isolate
      await Hive.initFlutter();
      if (!Hive.isAdapterRegistered(0)) {
        Hive.registerAdapter(FileRecordAdapter());
      }
      if (!Hive.isAdapterRegistered(1)) {
        Hive.registerAdapter(FolderRecordAdapter());
      }
      if (!Hive.isAdapterRegistered(2)) {
        Hive.registerAdapter(DownloadJobAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(PendingActionAdapter());
      }
      if (!Hive.isAdapterRegistered(4)) {
        Hive.registerAdapter(BackupRuleAdapter());
      }
      if (!Hive.isAdapterRegistered(5)) {
        Hive.registerAdapter(BackupLedgerEntryAdapter());
      }

      // The periodic task performs a cheap Hive-only due-check. Android then
      // schedules a foreground one-off worker for the actual upload pass.
      if (task == AutoBackupScheduler.periodicTaskName) {
        final rulesBox = await Hive.openBox<BackupRule>(
          AppConstants.backupRulesBox,
        );
        final stateBox = await Hive.openBox<bool>(
          AppConstants.autoBackupStateBox,
        );
        final leaseBox = await Hive.openBox<String>(
          AppConstants.backupRunLeaseBox,
        );
        final scheduler = AutoBackupScheduler(
          rulesBox: rulesBox,
          stateBox: stateBox,
          leaseBox: leaseBox,
        );
        try {
          final armed = await scheduler.checkDueInBackground();
          debugPrint("WorkManager: autoBackupCheck due=$armed");
          if (!kIsWeb && Platform.isAndroid && armed) {
            await scheduler.scheduleBackgroundRun();
          }
          await Hive.close();
          return true; // check completed successfully (armed or not)
        } catch (e) {
          debugPrint("WorkManager: autoBackupCheck failed: $e");
          await Hive.close();
          return false; // explicit failure → Workmanager retries with backoff
        }
      }

      if (task == AutoBackupScheduler.backgroundRunTaskName) {
        final outcome = await AutoBackupBackgroundRunner.runProduction();
        debugPrint(
          "WorkManager: background backup result=${outcome.status.name} "
          "label=${outcome.label}",
        );
        final summary = 'Background backup result=${outcome.status.name} '
            'photos=${outcome.uploadedPhotos} '
            'videos=${outcome.uploadedVideos} '
            'skipped=${outcome.skippedUnresolvable}';
        if (outcome.status == BackupRunStatus.failed || outcome.needsRetry) {
          AppLogger.e('$summary reason=${outcome.label}', tag: 'AutoBackup');
        } else {
          AppLogger.i(summary, tag: 'AutoBackup');
        }
        await Hive.close();
        return outcome.status != BackupRunStatus.failed;
      }

      final pendingBox = await Hive.openBox<PendingAction>(
        AppConstants.pendingActionsBox,
      );

      if (pendingBox.isEmpty) {
        debugPrint("WorkManager: no pending actions — skipping sync.");
        await Hive.close();
        return true;
      }

      // Note: Full queue processing requires active Telegram network services,
      // which are managed in the main isolate by SyncQueueService on launch and
      // periodic 30s timers. This background isolate task verifies queue persistence.
      debugPrint(
        "WorkManager: ${pendingBox.length} pending action(s) detected in local queue. "
        "Queue processing is dispatched by SyncQueueService on app start/resume.",
      );

      await Hive.close();
      return true;
    } catch (e, st) {
      debugPrint("WorkManager: background task failed: $e");
      AppLogger.e(
        'Background task "$task" failed: $e',
        tag: 'BackgroundTask',
        error: e,
        stackTrace: st,
      );
      return false;
    }
  });
}

/// Main application entry point initializing core bindings and persistence.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final isFlutterTest =
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
  if (!isFlutterTest) {
    MediaKit.ensureInitialized();
  }

  // Initialize WorkManager only on Android and iOS; desktop and web builds
  // have no background-task implementation for this pipeline.
  if (PlatformSupport.supportsBackgroundTasks) {
    try {
      Workmanager().initialize(callbackDispatcher);
    } catch (e) {
      debugPrint("Workmanager init warning: $e");
    }
  }

  // Load environment variables from .env
  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint("Warning: Could not load .env file: $e");
  }

  // Initialize Hive local database
  await Hive.initFlutter();
  if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(FileRecordAdapter());
  if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(FolderRecordAdapter());
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(DownloadJobAdapter());
  if (!Hive.isAdapterRegistered(3)) {
    Hive.registerAdapter(PendingActionAdapter());
  }
  if (!Hive.isAdapterRegistered(4)) {
    Hive.registerAdapter(BackupRuleAdapter());
  }
  if (!Hive.isAdapterRegistered(5)) {
    Hive.registerAdapter(BackupLedgerEntryAdapter());
  }
  await HiveService.openBoxDefensively<FileRecord>(AppConstants.filesBox);
  await HiveService.openBoxDefensively<FolderRecord>(AppConstants.foldersBox);
  await HiveService.openBoxDefensively<DownloadJob>(AppConstants.downloadsBox);
  await HiveService.openBoxDefensively<PendingAction>(
    AppConstants.pendingActionsBox,
    preserveQuarantine: true,
  );
  await HiveService.openBoxDefensively(AppConstants.webSharesBox);
  await HiveService.openBoxDefensively(AppConstants.uploadChunksBox);
  await HiveService.openBoxDefensively<int>(AppConstants.partitionSyncBox);
  await HiveService.openBoxDefensively<BackupRule>(AppConstants.backupRulesBox);
  await HiveService.openBoxDefensively<BackupLedgerEntry>(
    AppConstants.backupLedgerBox,
  );
  await HiveService.openBoxDefensively<bool>(AppConstants.autoBackupStateBox);
  await HiveService.openBoxDefensively<String>(AppConstants.backupRunLeaseBox);

  // Initialize ErrorLogService & Hive Box
  await ErrorLogService.instance.init();

  // Setup Global Error Handlers to record uncaught crashes
  ErrorCapture.install(tag: 'FlutterUI');

  // Initialize Theme Service
  await ThemeService.instance.init();

  // Enforce user cache budget limit on startup
  await AppCacheManager.instance.enforceCacheLimit();

  // Lock mobile devices to portrait. Desktop and web windows stay resizable.
  if (PlatformSupport.supportsOrientationLock) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  // Start listening before the first route so cold-start shares survive the
  // splash/login flow and can be handled after the upload services are ready.
  await IncomingShareService.instance.initialize();

  runApp(const TelStorageApp());
}
