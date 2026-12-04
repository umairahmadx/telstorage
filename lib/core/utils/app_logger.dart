/*
 * File: app_logger.dart
 * Description: Centralized app logger. Every level (debug/info/warning/error)
 * is printed to the console AND persisted to ErrorLogService, so the Bug
 * Report screen captures all diagnostic output automatically with no per-site
 * bookkeeping. Errors and warnings auto-attach a stack trace when the caller
 * does not supply one.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import '../models/error_log_record.dart';
import '../services/error_log_service.dart';

/// Centralized app logger. Use [AppLogger.d/i/w/e] throughout the codebase.
///
/// Console verbosity: debug in debug builds, warning in release builds.
/// Persistence: every level is written to [ErrorLogService] regardless of
/// build mode (verbose capture is what makes the Bug Report useful). The
/// persisted record carries the level, tag, error text, and a stack trace.
class AppLogger {
  AppLogger._();

  static final _logger = Logger(
    printer: PrettyPrinter(
      methodCount: 0,
      errorMethodCount: 8,
      lineLength: 100,
      colors: true,
      printEmojis: true,
      dateTimeFormat: DateTimeFormat.none,
    ),
    // Console level only. Persistence goes through ErrorLogService and is not
    // filtered by this value.
    level: kReleaseMode ? Level.warning : Level.debug,
    filter: ProductionFilter(),
  );

  /// Logs a verbose diagnostic message (persisted as [ErrorLogLevel.debug]).
  static void d(String message, {String? tag, Object? error}) {
    _logger.d(tag != null ? '[$tag] $message' : message, error: error);
    _persist(
      level: ErrorLogLevel.debug,
      message: message,
      tag: tag,
      error: error,
    );
  }

  /// Logs an informational message (persisted as [ErrorLogLevel.info]).
  static void i(String message, {String? tag}) {
    _logger.i(tag != null ? '[$tag] $message' : message);
    _persist(level: ErrorLogLevel.info, message: message, tag: tag);
  }

  /// Logs a warning (persisted as [ErrorLogLevel.warning]).
  ///
  /// A stack trace is attached automatically when [stackTrace] is omitted so
  /// the report shows where the warning came from.
  static void w(String message,
      {String? tag, Object? error, StackTrace? stackTrace}) {
    final trace = stackTrace ?? StackTrace.current;
    _logger.w(tag != null ? '[$tag] $message' : message, error: error);
    _persist(
      level: ErrorLogLevel.warning,
      message: message,
      tag: tag,
      error: error,
      stackTrace: trace,
    );
  }

  /// Logs an error (persisted as [ErrorLogLevel.error]).
  ///
  /// A stack trace is attached automatically when [stackTrace] is omitted.
  static void e(String message,
      {String? tag, Object? error, StackTrace? stackTrace}) {
    final trace = stackTrace ?? StackTrace.current;
    _logger.e(tag != null ? '[$tag] $message' : message,
        error: error, stackTrace: trace);
    _persist(
      level: ErrorLogLevel.error,
      message: message,
      tag: tag,
      error: error,
      stackTrace: trace,
    );
  }

  /// Forward one record to the diagnostics service, never throwing.
  ///
  /// Persistence is fire-and-forget: logging must never block or crash the
  /// path being logged, and a failure inside the service is swallowed there.
  static void _persist({
    required ErrorLogLevel level,
    required String message,
    String? tag,
    Object? error,
    StackTrace? stackTrace,
  }) {
    try {
      final service = ErrorLogService.instance;
      if (!service.captureEnabled) return;
      unawaited(service.addRecord(
        level: level,
        message: message,
        tag: tag,
        error: error,
        stackTrace: stackTrace,
      ));
    } catch (_) {
      // Diagnostics must never break the caller.
    }
  }
}
