/*
 * File: connectivity_io.dart
 * Description: Lightweight connectivity check for native platforms with test mock override.
 */

import 'dart:io';
import 'package:flutter/foundation.dart';

/// Returns whether [interfaceName] looks like a Wi-Fi or Ethernet adapter.
///
/// Interface names differ per platform: Android/Linux use `wlan*`/`wl*`/
/// `eth*`/`en*`, while Windows uses friendly names such as `Wi-Fi`,
/// `Wireless Network Connection`, and `Ethernet`.
@visibleForTesting
bool isUnmeteredInterfaceName(String interfaceName) {
  final name = interfaceName.trim().toLowerCase();
  if (name.isEmpty) return false;
  return name.startsWith('wi-fi') ||
      name.startsWith('wifi') ||
      name.startsWith('wireless') ||
      name.startsWith('wlan') ||
      name.startsWith('wl') ||
      name.startsWith('eth') ||
      name.startsWith('en');
}

/// Lightweight connectivity check for native platforms.
class Connectivity {
  /// Test override hook for deterministic connectivity simulation.
  @visibleForTesting
  static bool? mockConnectionStatus;

  /// Test override hook for deterministic unmetered-network simulation.
  @visibleForTesting
  static bool? mockUnmeteredStatus;

  static Future<bool> hasConnection() async {
    if (mockConnectionStatus != null) {
      return mockConnectionStatus!;
    }
    try {
      final result = await InternetAddress.lookup('google.com').timeout(
        const Duration(seconds: 3),
      );
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Whether the active network is unmetered (Wi-Fi/Ethernet).
  ///
  /// Uses interface names as a heuristic via [isUnmeteredInterfaceName];
  /// cellular (`rmnet*`, `ccmni*`, `pdp*`, `wwan*`) and VPN (`tun*`) do not
  /// count. This is a best-effort check — tethered hotspots and VPN-over-Wi-Fi
  /// may be misclassified, so callers must treat a `true` result as advisory.
  static Future<bool> isUnmetered() async {
    if (mockUnmeteredStatus != null) {
      return mockUnmeteredStatus!;
    }
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      for (final interface in interfaces) {
        if (isUnmeteredInterfaceName(interface.name) &&
            interface.addresses.isNotEmpty) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}

class OfflineException implements Exception {
  final String message;
  OfflineException(
      [this.message =
          'No internet connection. Please check your network settings.']);

  @override
  String toString() => message;
}
