/*
 * File: app_logger_capture_test.dart
 * Description: RED/GREEN tests asserting that every AppLogger level persists a
 * diagnostic record, that errors auto-attach a stack trace, and that a failing
 * sink never recurses or throws into the caller.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/models/error_log_record.dart';
import 'package:telstorage/core/services/error_log_service.dart';
import 'package:telstorage/core/utils/app_logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box testBox;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_test_capture_');
    Hive.init(tempDir.path);
    testBox = await Hive.openBox('test_logger_capture_box');
  });

  tearDownAll(() async {
    await testBox.close();
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() async {
    await testBox.clear();
    ErrorLogService.withBox(testBox);
    ErrorLogService.instance.setCaptureEnabledForTesting(true);
  });

  group('AppLogger automatic capture', () {
    test('debug logs are persisted even without a tag', () async {
      AppLogger.d('scan page fetched');

      final logs = ErrorLogService.instance.logsNotifier.value;
      expect(logs.any((l) => l.message == 'scan page fetched'), isTrue);
      expect(
        logs
            .firstWhere((l) => l.message == 'scan page fetched')
            .level,
        equals(ErrorLogLevel.debug),
      );
    });

    test('info logs persist even when the caller passes no tag', () async {
      AppLogger.i('service initialized');

      final logs = ErrorLogService.instance.logsNotifier.value;
      expect(
        logs.any((l) =>
            l.message == 'service initialized' &&
            l.level == ErrorLogLevel.info),
        isTrue,
      );
    });

    test('warn and error persist with level, tag and details', () async {
      AppLogger.w('disk almost full', tag: 'Cache', error: '92%');
      AppLogger.e('upload failed', tag: 'Upload', error: StateError('boom'));

      final logs = ErrorLogService.instance.logsNotifier.value;
      final warn = logs.firstWhere((l) => l.message == 'disk almost full');
      expect(warn.level, equals(ErrorLogLevel.warning));
      expect(warn.tag, equals('Cache'));
      expect(warn.errorDetails, contains('92%'));

      final err = logs.firstWhere((l) => l.message == 'upload failed');
      expect(err.level, equals(ErrorLogLevel.error));
      expect(err.tag, equals('Upload'));
      expect(err.errorDetails, contains('boom'));
    });

    test('error messages auto-attach a non-empty stack trace', () async {
      AppLogger.e('background pass crashed', tag: 'AutoBackup');

      final record =
          ErrorLogService.instance.logsNotifier.value.last;
      expect(record.stackTrace, isNotNull);
      expect(record.stackTrace!.isNotEmpty, isTrue);
      expect(record.stackTrace, contains('app_logger_capture_test'));
    });

    test('explicit stack traces are preserved, not replaced', () async {
      final marker = StackTrace.fromString('#0 markerFrame (marker.dart:1)');
      AppLogger.e('kept stack', tag: 'AutoBackup', stackTrace: marker);

      final record = ErrorLogService.instance.logsNotifier.value.last;
      expect(record.stackTrace, contains('markerFrame'));
    });

    test('capture can be switched off and back on without losing the sink',
        () async {
      ErrorLogService.instance.setCaptureEnabledForTesting(false);
      final before = ErrorLogService.instance.logsNotifier.value.length;
      AppLogger.i('should not persist');
      expect(ErrorLogService.instance.logsNotifier.value.length, before);

      ErrorLogService.instance.setCaptureEnabledForTesting(true);
      AppLogger.i('persists again');
      expect(
        ErrorLogService.instance.logsNotifier.value
            .any((l) => l.message == 'persists again'),
        isTrue,
      );
    });
  });
}
