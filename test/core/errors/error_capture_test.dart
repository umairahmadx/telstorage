/*
 * File: error_capture_test.dart
 * Description: RED/GREEN tests asserting that the global error-capture helper
 * routes uncaught framework and platform errors into the diagnostic log and
 * never throws back into the framework.
 */

import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/errors/error_capture.dart';
import 'package:telstorage/core/models/error_log_record.dart';
import 'package:telstorage/core/services/error_log_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory? tempDir;
  late Box testBox;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_test_capture_glob');
    Hive.init(tempDir!.path);
    testBox = await Hive.openBox('test_error_capture_box');
  });

  tearDownAll(() async {
    await testBox.close();
    ErrorCapture.uninstallForTesting();
    try {
      if (tempDir!.existsSync()) {
        tempDir!.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() async {
    await testBox.clear();
    ErrorCapture.uninstallForTesting();
    ErrorLogService.withBox(testBox);
    ErrorLogService.instance.setCaptureEnabledForTesting(true);
  });

  group('ErrorCapture', () {
    test('installs handlers and records uncaught platform errors', () {
      ErrorCapture.install(tag: 'TestIsolate');
      expect(ErrorCapture.isInstalled, isTrue);

      final handled = PlatformDispatcher.instance.onError!(
        StateError('isolate boom'),
        StackTrace.fromString('#0 boom (isolate.dart:1)'),
      );

      expect(handled, isTrue,
          reason: 'Handler must swallow the error to keep the isolate alive');

      final logs = ErrorLogService.instance.logsNotifier.value;
      final record = logs.last;
      expect(record.tag, equals('TestIsolate'));
      expect(record.message, contains('isolate boom'));
      expect(record.stackTrace, contains('isolate.dart'));
      expect(record.level, equals(ErrorLogLevel.error));
    });

    test('passes through to a previous handler after recording', () {
      var delegated = 0;
      PlatformDispatcher.instance.onError = (error, stack) {
        delegated++;
        return false;
      };

      ErrorCapture.install(tag: 'Chain');
      PlatformDispatcher.instance.onError!(
        StateError('chain boom'),
        StackTrace.current,
      );

      expect(delegated, equals(1));
      // The chained handler returned false, so the public result is false too.
      expect(
        ErrorLogService.instance.logsNotifier.value.last.message,
        contains('chain boom'),
      );
    });

    test('uninstall restores the prior platform handler', () {
      PlatformDispatcher.instance.onError = (error, stack) => false;
      ErrorCapture.install(tag: 'Restore');
      ErrorCapture.uninstallForTesting();

      expect(ErrorCapture.isInstalled, isFalse);
      expect(
          PlatformDispatcher.instance.onError!(
              StateError('x'), StackTrace.current),
          isFalse);
    });
  });
}
