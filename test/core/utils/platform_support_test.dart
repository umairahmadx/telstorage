/*
 * File: platform_support_test.dart
 * Description: Unit tests for PlatformSupport capability flags across mobile and desktop target overrides.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/platform_support.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('PlatformSupport', () {
    test('Windows, Linux, and macOS resolve as desktop targets', () {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(PlatformSupport.isDesktop, isTrue, reason: '$platform');
        expect(PlatformSupport.isMobile, isFalse, reason: '$platform');
        expect(
          PlatformSupport.supportsBackgroundTasks,
          isFalse,
          reason: '$platform',
        );
        expect(
          PlatformSupport.supportsOrientationLock,
          isFalse,
          reason: '$platform',
        );
        expect(
          PlatformSupport.supportsLocalFilesystem,
          isTrue,
          reason: '$platform',
        );
      }
    });

    test('Android and iOS resolve as mobile targets with background tasks', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(PlatformSupport.isMobile, isTrue, reason: '$platform');
        expect(PlatformSupport.isDesktop, isFalse, reason: '$platform');
        expect(
          PlatformSupport.supportsDeviceMediaLibrary,
          isTrue,
          reason: '$platform',
        );
        expect(
          PlatformSupport.supportsBackgroundTasks,
          isTrue,
          reason: '$platform',
        );
        expect(
          PlatformSupport.supportsOrientationLock,
          isTrue,
          reason: '$platform',
        );
      }
    });

    test('Windows and Linux lack a photo library plugin', () {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          PlatformSupport.supportsDeviceMediaLibrary,
          isFalse,
          reason: '$platform',
        );
      }
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(PlatformSupport.supportsDeviceMediaLibrary, isTrue);
    });
  });
}
