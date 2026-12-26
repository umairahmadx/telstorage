/*
 * File: notification_completion_id_test.dart
 * Description: Regression test ensuring completion notifications posted in the
 * same second receive distinct notification ids instead of overwriting.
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

  test('same-second completion notifications get distinct ids', () async {
    final ids = <int>[];
    for (var i = 0; i < 3; i++) {
      await NotificationService.instance.showCompletionNotification(
        title: 'Done',
        body: 'File $i completed',
      );
      ids.add(NotificationService.lastCompletionNotificationIdForTesting!);
    }

    expect(ids.toSet().length, equals(3));
    expect(ids.every((id) => id > 0 && id <= 0x7fffffff), isTrue);
  });
}
