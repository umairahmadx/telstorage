/*
 * File: secure_storage.dart
 * Description: Single, shared FlutterSecureStorage configuration so credentials
 * are readable by iOS background tasks. Default keychain accessibility
 * (`unlocked`) is unreadable while the phone is locked after a reboot, which
 * would make a scheduled backup fail at the credential read.
 */

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Shared secure-storage instance for credentials read by both the app and the
/// background isolate.
///
/// `first_unlock` keeps items encrypted at rest but readable once the device
/// has been unlocked after a reboot — the platform-supported way for a
/// background task to read the bot token without prompting the user.
///
/// Note: this only applies to values written with this instance. Values
/// written earlier under the default `unlocked` accessibility remain readable
/// in the foreground; [migrateToFirstUnlock] re-writes them so background
/// reads succeed too.
class SecureStorage {
  SecureStorage._();

  /// The shared instance used everywhere credentials are written or read.
  ///
  /// Android options are deliberately left at the plugin default so previously
  /// stored values remain readable; only the iOS accessibility differs.
  static const FlutterSecureStorage instance = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock,
    ),
  );

  /// Re-writes any value saved under the old default accessibility.
  ///
  /// Safe to call repeatedly: it reads through the same instance and writes
  /// back only when a value exists, so after the first successful pass the
  /// values are already `first_unlock` and the write is a no-op update.
  static Future<void> migrateToFirstUnlock(Iterable<String> keys) async {
    for (final key in keys) {
      try {
        final value = await instance.read(key: key);
        if (value == null) continue;
        // Re-write so the item is re-created with first_unlock accessibility.
        await instance.write(key: key, value: value);
      } catch (_) {
        // Migration is opportunistic; a failure here must not block startup.
      }
    }
  }
}
