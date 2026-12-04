/*
 * File: error_capture.dart
 * Description: Installs process-wide uncaught-error handlers so crashes in the
 * UI isolate and the WorkManager background isolate are recorded in the
 * diagnostics log automatically, instead of only reaching the console.
 */

import 'package:flutter/foundation.dart';

import '../models/error_log_record.dart';
import '../services/error_log_service.dart';

/// Routes uncaught errors — framework build/paint errors and platform async
/// errors — into [ErrorLogService].
///
/// Both the UI isolate (`main`) and the WorkManager dispatcher install this.
/// It chains to any previously registered handler, so Flutter's default
/// console presenter still runs and a host's own handler is not dropped.
abstract final class ErrorCapture {
  static bool _installed = false;
  static void Function(FlutterErrorDetails)? _previousFlutterOnError;
  static bool Function(Object, StackTrace)? _previousPlatformOnError;

  /// Whether handlers are currently installed.
  static bool get isInstalled => _installed;

  /// Installs the capture handlers, tagged with [tag] on every record.
  ///
  /// Calling it twice is a no-op beyond refreshing the tag, so an isolate that
  /// re-runs initialization does not stack handlers.
  static void install({String tag = 'Uncaught'}) {
    if (_installed) return;
    _installed = true;

    _previousFlutterOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      _record(
        tag: tag,
        message: details.exceptionAsString(),
        error: details.exception,
        stackTrace: details.stack,
        metadata: {'library': details.library ?? 'unknown'},
      );
      // Preserve Flutter's default presentation (prints to console).
      try {
        _previousFlutterOnError?.call(details);
      } catch (_) {}
    };

    _previousPlatformOnError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      _record(
        tag: tag,
        message: error.toString(),
        error: error,
        stackTrace: stack,
      );
      try {
        final prior = _previousPlatformOnError;
        if (prior != null) return prior(error, stack);
      } catch (_) {}
      // Swallow by default so the isolate survives to finish its work.
      return true;
    };
  }

  /// Restores the handlers that were present before [install]. Test-only.
  @visibleForTesting
  static void uninstallForTesting() {
    if (!_installed) return;
    FlutterError.onError = _previousFlutterOnError;
    PlatformDispatcher.instance.onError = _previousPlatformOnError;
    _previousFlutterOnError = null;
    _previousPlatformOnError = null;
    _installed = false;
  }

  /// Records one uncaught error, never throwing back into the framework.
  static void _record({
    required String tag,
    required String message,
    required Object? error,
    required StackTrace? stackTrace,
    Map<String, dynamic>? metadata,
  }) {
    try {
      final service = ErrorLogService.instance;
      service.addRecord(
        level: ErrorLogLevel.error,
        tag: tag,
        message: message,
        error: error,
        stackTrace: stackTrace,
        metadata: metadata,
      );
    } catch (_) {
      // A crash while reporting a crash must stay invisible.
    }
  }
}
