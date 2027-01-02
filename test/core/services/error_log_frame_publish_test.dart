/*
 * File: error_log_frame_publish_test.dart
 * Description: Regression test ensuring multiple diagnostics logged during one frame are all published in order.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/error_log_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('records logged during one frame are all published',
      (tester) async {
    ErrorLogService.resetInstance();
    addTearDown(ErrorLogService.resetInstance);
    final service = ErrorLogService.instance;
    var logged = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (_) {
            if (!logged) {
              logged = true;
              service.logInfo('frame first', tag: 'Test');
              service.logInfo('frame second', tag: 'Test');
            }
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();

    final messages =
        service.logsNotifier.value.map((log) => log.message).toList();
    expect(messages, equals(['frame first', 'frame second']));
  });
}
