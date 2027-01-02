/*
 * File: notification_platform_details_test.dart
 * Description: Unit tests verifying notification settings and details cover every supported platform.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/notification_platform_details.dart';

void main() {
  test('initialization settings populate Android, Apple, desktop, and web', () {
    final settings = buildNotificationInitializationSettings();
    expect(settings.android, isNotNull);
    expect(settings.iOS, isNotNull);
    expect(settings.macOS, isNotNull);
    expect(settings.linux, isNotNull);
    expect(settings.windows, isNotNull);
    expect(settings.web, isNotNull);
  });

  test('notification details include desktop and web fallbacks', () {
    final details = buildNotificationDetails(presentAlert: false);
    expect(details.iOS?.presentAlert, isFalse);
    expect(details.macOS?.presentAlert, isFalse);
    expect(details.linux, isNotNull);
    expect(details.windows, isNotNull);
    expect(details.web, isNotNull);
  });
}
