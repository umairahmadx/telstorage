/*
 * File: notification_platform_details.dart
 * Description: Cross-platform initialization settings and notification details builders for local transfer notifications.
 */

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Stable Windows toast activation GUID for TelStorage notifications.
const String _windowsNotificationGuid = '8f4c2a1e-5d7b-4e9a-b3c6-2a1f0d8e7c4b';

/// Default Darwin initialization settings shared by iOS and macOS.
const DarwinInitializationSettings _darwinInitSettings =
    DarwinInitializationSettings(
  requestAlertPermission: false,
  requestBadgePermission: false,
  requestSoundPermission: false,
);

/// Builds initialization settings covering every supported notification target.
InitializationSettings buildNotificationInitializationSettings() {
  return const InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/launcher_icon'),
    iOS: _darwinInitSettings,
    macOS: _darwinInitSettings,
    linux: LinuxInitializationSettings(defaultActionName: 'Open TelStorage'),
    windows: WindowsInitializationSettings(
      appName: 'TelStorage',
      appUserModelId: 'com.umair.telstorage',
      guid: _windowsNotificationGuid,
    ),
    web: WebInitializationSettings(),
  );
}

/// Builds notification details with the Android payload plus desktop/web fallbacks.
NotificationDetails buildNotificationDetails({
  AndroidNotificationDetails? android,
  bool presentAlert = true,
}) {
  return NotificationDetails(
    android: android,
    iOS: DarwinNotificationDetails(
      presentAlert: presentAlert,
      presentBadge: presentAlert,
      presentSound: presentAlert,
    ),
    macOS: DarwinNotificationDetails(
      presentAlert: presentAlert,
      presentBadge: presentAlert,
      presentSound: presentAlert,
    ),
    linux: const LinuxNotificationDetails(defaultActionName: 'Open TelStorage'),
    windows: const WindowsNotificationDetails(),
    web: const WebNotificationDetails(),
  );
}

/// Requests browser notification permission from a user-initiated action on web.
///
/// Resolves to null and is a no-op on non-web platforms.
Future<void> requestWebNotificationsPermission(
  FlutterLocalNotificationsPlugin plugin,
) async {
  await plugin
      .resolvePlatformSpecificImplementation<
          WebFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();
}
