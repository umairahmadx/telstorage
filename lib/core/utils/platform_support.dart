/*
 * File: platform_support.dart
 * Description: Centralized capability checks for platform-specific features across Android, iOS, desktop, and web.
 */

import 'package:flutter/foundation.dart';

/// Capability flags describing what the current Flutter target can support.
///
/// Capabilities are derived from [defaultTargetPlatform] and [kIsWeb] so they
/// can be exercised in tests with `debugDefaultTargetPlatformOverride`.
abstract final class PlatformSupport {
  /// Whether the app is running in a browser.
  static bool get isWeb => kIsWeb;

  /// Whether the current target is Windows, Linux, or macOS.
  static bool get isDesktop =>
      !kIsWeb && isDesktopTarget(defaultTargetPlatform);

  /// Whether the current target is Android or iOS.
  static bool get isMobile => !kIsWeb && isMobileTarget(defaultTargetPlatform);

  /// Whether the OS exposes a photo/video gallery through photo_manager.
  static bool get supportsDeviceMediaLibrary =>
      !kIsWeb &&
      (isMobileTarget(defaultTargetPlatform) ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Whether Workmanager background tasks are wired for this target.
  static bool get supportsBackgroundTasks => isMobile;

  /// Whether portrait orientation locking should be applied.
  static bool get supportsOrientationLock => isMobile;

  /// Whether dart:io file paths can be read and written.
  static bool get supportsLocalFilesystem => !kIsWeb;

  /// Whether recursive directory upload from a local path is available.
  static bool get supportsFolderUpload => !kIsWeb;

  /// Whether the target is a native mobile OS.
  static bool isMobileTarget(TargetPlatform platform) =>
      platform == TargetPlatform.android || platform == TargetPlatform.iOS;

  /// Whether the target is a desktop OS.
  static bool isDesktopTarget(TargetPlatform platform) =>
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;
}
