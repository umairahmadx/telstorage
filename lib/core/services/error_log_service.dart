/*
 * File: error_log_service.dart
 * Description: Centralized diagnostic log store with Hive persistence, FIFO
 * capping, automatic capture of every AppLogger level, isolation-safe
 * initialization, and exportable reports carrying app/OS/isolate metadata.
 */

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:hive/hive.dart';
import 'package:intl/intl.dart';
import '../constants/app_constants.dart';
import '../models/error_log_record.dart';
import 'hive_service.dart';

/// Central service managing error logs, warnings, and diagnostic records.
///
/// This is the single write path for the diagnostics screen. [AppLogger]
/// forwards every level (debug/info/warning/error) here through
/// [addRecord], so no call site has to remember to persist. Writes are
/// best-effort and never throw into the caller: a background isolate with a
/// closed or busy box must not crash the work it is logging for.
class ErrorLogService {
  static ErrorLogService? _instance;

  /// Singleton accessor for ErrorLogService.
  static ErrorLogService get instance => _instance ??= ErrorLogService._();

  Box? _box;

  /// Guards against re-entrant writes (a failure while persisting a log must
  /// not itself invoke the logger and recurse).
  bool _writing = false;

  /// Monotonic counter making record ids unique within a millisecond.
  int _sequence = 0;

  /// Capture can be switched off in tests or during teardown.
  bool _captureEnabled = true;

  /// True while the most recent [refresh] is still running, so a resume storm
  /// cannot close the box out from under a concurrent write.
  bool _refreshing = false;

  final ValueNotifier<List<ErrorLogRecord>> _logsNotifier =
      ValueNotifier<List<ErrorLogRecord>>([]);

  /// Notifier exposing the chronological list of logged records.
  ValueNotifier<List<ErrorLogRecord>> get logsNotifier => _logsNotifier;

  /// Maximum number of logs retained before oldest are pruned (FIFO).
  ///
  /// Sized for verbose debug capture: 200 was too small once every debug line
  /// persisted, and representative errors were evicted within minutes.
  static const int maxLogCapacity = 1000;

  /// Hard cap on a single message so a giant payload cannot bloat a record.
  static const int maxMessageLength = 8000;

  ErrorLogService._();

  /// Constructor for dependency injection and testing.
  @visibleForTesting
  ErrorLogService.withBox(Box box) {
    _instance = this;
    _box = box;
    _loadLogs();
  }

  /// Resets instance for testing purposes.
  @visibleForTesting
  static void resetInstance() {
    _instance = null;
  }

  /// Toggles persistence for tests.
  @visibleForTesting
  void setCaptureEnabledForTesting(bool value) => _captureEnabled = value;

  /// Whether records are currently persisted. The logger consults this before
  /// writing, and tests toggle it to isolate capture.
  bool get captureEnabled => _captureEnabled;

  /// Initializes the service and opens its Hive persistence box defensively.
  ///
  /// Safe to call from the UI isolate and the WorkManager isolate: an
  /// already-open box is reused instead of reopened (Hive boxes are shared
  /// per process), and any failure degrades to in-memory capture.
  Future<void> init() async {
    try {
      _box = await HiveService.openBoxDefensively(AppConstants.errorLogsBox);
      _loadLogs();
    } catch (e) {
      debugPrint('ErrorLogService: init failed: $e');
      _box = Hive.isBoxOpen(AppConstants.errorLogsBox)
          ? Hive.box(AppConstants.errorLogsBox)
          : null;
    }
  }

  /// Reloads logs written by a separate background isolate.
  ///
  /// Never closes the box: the same process may be writing to it (background
  /// pass finishing as the app resumes), and closing it would drop writes.
  /// Re-reading the open box is enough to pick up rows written elsewhere.
  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      if (_box == null || !_box!.isOpen) {
        await init();
      } else {
        _loadLogs();
      }
    } catch (e) {
      debugPrint('ErrorLogService: failed to refresh logs: $e');
      _loadLogs();
    } finally {
      _refreshing = false;
    }
  }

  void _loadLogs() {
    if (_box == null || !_box!.isOpen) return;
    final records = <ErrorLogRecord>[];
    for (final raw in _box!.values) {
      if (raw is Map) {
        try {
          records.add(ErrorLogRecord.fromMap(raw));
        } catch (e) {
          debugPrint('ErrorLogService: failed to parse log entry: $e');
        }
      }
    }
    records.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    _logsNotifier.value = records;
  }

  /// Records an error event with optional details, stack trace, and metadata.
  ///
  /// [stackTrace] accepts a [StackTrace] or its string form so existing
  /// callers and tests can pass either.
  Future<void> logError(
    String message, {
    String? tag,
    Object? error,
    dynamic stackTrace,
    Map<String, dynamic>? metadata,
  }) =>
      addRecord(
        level: ErrorLogLevel.error,
        tag: tag,
        message: message,
        error: error,
        stackTrace: _normalizeStack(stackTrace),
        metadata: metadata,
      );

  /// Records a warning event.
  Future<void> logWarning(
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? metadata,
  }) =>
      addRecord(
        level: ErrorLogLevel.warning,
        tag: tag,
        message: message,
        error: error,
        stackTrace: stackTrace,
        metadata: metadata,
      );

  /// Records an informational diagnostic event.
  Future<void> logInfo(
    String message, {
    String? tag,
    Map<String, dynamic>? metadata,
  }) =>
      addRecord(
        level: ErrorLogLevel.info,
        tag: tag,
        message: message,
        metadata: metadata,
      );

  /// Records a verbose diagnostic event (debug-level).
  Future<void> logDebug(
    String message, {
    String? tag,
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? metadata,
  }) =>
      addRecord(
        level: ErrorLogLevel.debug,
        tag: tag,
        message: message,
        error: error,
        stackTrace: stackTrace,
        metadata: metadata,
      );

  /// The single write path for every persisted diagnostic record.
  ///
  /// Never throws and never recurses: if Hive persistence fails, the record
  /// still lands in the in-memory list so it remains visible in the session.
  Future<void> addRecord({
    required ErrorLogLevel level,
    String? tag,
    required String message,
    Object? error,
    StackTrace? stackTrace,
    Map<String, dynamic>? metadata,
  }) async {
    if (!_captureEnabled) return;
    final record = ErrorLogRecord(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_sequence++}',
      timestamp: DateTime.now(),
      level: level,
      tag: tag ?? 'General',
      message: _truncate(message),
      errorDetails: error?.toString(),
      stackTrace: stackTrace?.toString(),
      metadata: metadata,
    );
    // The re-entrancy guard covers only the synchronous publish: a log emitted
    // while persisting (e.g. a Hive failure logging itself) must not recurse,
    // but a second independent log in the same tick must still be recorded.
    if (!_writing) {
      _writing = true;
      try {
        _publish(record);
      } catch (e) {
        debugPrint('ErrorLogService: publish failed: $e');
      } finally {
        _writing = false;
      }
    }
    await _persist(record);
  }

  /// Normalizes a stack trace that may be a [StackTrace] or a String.
  StackTrace? _normalizeStack(dynamic stackTrace) {
    if (stackTrace == null) return null;
    if (stackTrace is StackTrace) return stackTrace;
    return StackTrace.fromString(stackTrace.toString());
  }

  /// Truncates oversized messages so one bad record cannot bloat the box.
  String _truncate(String message) {
    if (message.length <= maxMessageLength) return message;
    return '${message.substring(0, maxMessageLength)}… [truncated]';
  }

  /// Appends the record to the in-memory list, capping at [maxLogCapacity].
  ///
  /// The notifier is updated post-frame when inside a frame to avoid
  /// setState-during-build, and directly otherwise. The record is appended to
  /// the latest notifier value when the callback runs so multiple records
  /// logged in one frame are not overwritten by stale snapshots.
  void _publish(ErrorLogRecord record) {
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.idle) {
        _appendToNotifier(record);
      } else {
        scheduler.addPostFrameCallback((_) => _appendToNotifier(record));
      }
    } catch (_) {
      _appendToNotifier(record);
    }
  }

  void _appendToNotifier(ErrorLogRecord record) {
    final updated = List<ErrorLogRecord>.from(_logsNotifier.value)..add(record);
    while (updated.length > maxLogCapacity) {
      updated.removeAt(0);
    }
    _logsNotifier.value = updated;
  }

  /// Persists a record to the Hive box, pruning FIFO beyond capacity.
  Future<void> _persist(ErrorLogRecord record) async {
    final box = _box;
    if (box == null || !box.isOpen) return;
    try {
      await box.add(record.toMap());
      while (box.length > maxLogCapacity) {
        await box.deleteAt(0);
      }
    } catch (e) {
      debugPrint('ErrorLogService: failed to persist error record: $e');
    }
  }

  /// Clears all stored error logs from memory and disk.
  ///
  /// Reads the box first: a background isolate may have written records that
  /// the UI has not refreshed into memory yet, and clearing without loading
  /// them would silently discard those rows.
  Future<void> clearLogs() async {
    final box = _box;
    if (box != null && box.isOpen) {
      try {
        // Load current rows so the in-memory list is authoritative, then clear.
        _loadLogs();
        await box.clear();
      } catch (e) {
        debugPrint('ErrorLogService: failed to clear box: $e');
      }
    }
    _logsNotifier.value = [];
  }

  /// Generates a plain-text diagnostic report suitable for exporting/sharing.
  ///
  /// If [logs] is provided, exports only those records; otherwise exports all
  /// stored logs. [appVersion] is supplied by the caller (the service itself
  /// has no package metadata and runs before/without plugin access in the
  /// background isolate).
  String exportDiagnosticReport(
      [List<ErrorLogRecord>? logs, String? appVersion]) {
    final targetLogs = logs ?? _logsNotifier.value;
    final buffer = StringBuffer();
    final nowFormatted =
        DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    buffer.writeln('========================================');
    buffer.writeln('TelStorage Diagnostic Report');
    buffer.writeln('Generated: $nowFormatted');
    buffer.writeln('App Version: ${appVersion ?? 'unknown'}');
    buffer.writeln('OS: ${_osLabel()}');
    buffer.writeln('Isolate: $isolateLabel');
    buffer.writeln('Total Logged Events: ${targetLogs.length}');
    buffer.writeln('========================================\n');

    if (targetLogs.isEmpty) {
      buffer.writeln('No errors or warnings recorded.');
      return buffer.toString();
    }

    for (final log in targetLogs) {
      final time = DateFormat('HH:mm:ss.SSS').format(log.timestamp);
      buffer.writeln(
          '[$time] [${log.level.name.toUpperCase()}] [${log.tag}] ${log.message}');
      if (log.errorDetails != null && log.errorDetails!.isNotEmpty) {
        buffer.writeln('  Details: ${log.errorDetails}');
      }
      if (log.metadata != null && log.metadata!.isNotEmpty) {
        buffer.writeln('  Metadata: ${log.metadata}');
      }
      if (log.stackTrace != null && log.stackTrace!.isNotEmpty) {
        buffer.writeln('  StackTrace:');
        buffer.writeln(
            log.stackTrace!.split('\n').map((l) => '    $l').join('\n'));
      }
      buffer.writeln('----------------------------------------');
    }

    return buffer.toString();
  }

  /// Label describing the isolate writing records (e.g. 'main', 'workmanager').
  ///
  /// The background dispatcher sets this before installing capture so reports
  /// from a background pass are distinguishable from UI-isolate records.
  String isolateLabel = 'main';

  /// Human-readable OS label; web-safe (no `dart:io` call on web).
  String _osLabel() {
    if (kIsWeb) return 'Web';
    try {
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    } catch (_) {
      return 'unknown';
    }
  }
}
