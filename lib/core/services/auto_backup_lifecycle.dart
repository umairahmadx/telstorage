/*
 * File: auto_backup_lifecycle.dart
 * Description: Foreground lifecycle bridge for consuming pending auto-backup work.
 */

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'auto_backup_scheduler.dart';
import '../utils/app_logger.dart';

/// Runs a pending auto-backup callback when the application resumes.
class AutoBackupLifecycleObserver with WidgetsBindingObserver {
  /// Callback that consumes pending foreground backup work.
  final Future<void> Function() onResume;

  /// Prevents overlapping resume-triggered backup consumption.
  bool _resumeInProgress = false;

  /// Constructs an observer for the supplied resume callback.
  AutoBackupLifecycleObserver({required this.onResume});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _resumeInProgress) return;
    unawaited(_consumePendingBackup());
  }

  /// Invokes the resume callback and releases the overlap guard.
  ///
  /// Also re-arms the iOS background schedule: BGProcessingTask requests are
  /// consumed on delivery, so a resume that does not re-submit one leaves iOS
  /// with nothing scheduled until the next cold launch.
  Future<void> _consumePendingBackup() async {
    _resumeInProgress = true;
    try {
      try {
        await AutoBackupScheduler.instance.scheduleIosRefresh();
      } catch (e, st) {
        AppLogger.w(
          'Could not re-arm iOS backup schedule on resume: $e',
          tag: 'AutoBackupLifecycle',
          error: e,
          stackTrace: st,
        );
      }
      await onResume();
    } catch (e, st) {
      AppLogger.w(
        'Resume backup check failed: $e',
        tag: 'AutoBackupLifecycle',
        error: e,
        stackTrace: st,
      );
    } finally {
      _resumeInProgress = false;
    }
  }
}
