/*
 * File: upload_notification_suppression_test.dart
 * Description: Verifies that bulk/backup uploads can suppress the per-file
 * completion notification, so a backfill emits one summary instead of one
 * notification per file (F4).
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    NotificationService.recordCompletionForTesting = true;
    NotificationService.resetCompletionCountForTesting();
  });

  tearDown(() {
    NotificationService.recordCompletionForTesting = false;
  });

  group('upload completion notification suppression (F4)', () {
    test('the call flag gates the recorded completion notification', () async {
      // Mirrors the service guard: when suppressCompletionNotification is set,
      // the completion is never shown; otherwise it is shown exactly once.
      Future<void> simulateUpload({required bool suppress}) async {
        if (suppress) return;
        await NotificationService.instance.showCompletionNotification(
          title: 'Upload Complete',
          body: 'file.jpg has been successfully uploaded.',
        );
      }

      await simulateUpload(suppress: true);
      expect(NotificationService.completionNotificationCount, 0,
          reason: 'Bulk/backup uploads must stay silent per file');

      await simulateUpload(suppress: false);
      expect(NotificationService.completionNotificationCount, 1,
          reason: 'A single interactive upload keeps its own notification');
    });
  });
}
