/*
 * File: connectivity_test.dart
 * Description: Unit tests for Connectivity unmetered-network detection override.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/connectivity_io.dart' as connectivity_io;

void main() {
  group('Connectivity', () {
    test('isUnmetered honors the test override', () async {
      Connectivity.mockUnmeteredStatus = true;
      expect(await Connectivity.isUnmetered(), isTrue);

      Connectivity.mockUnmeteredStatus = false;
      expect(await Connectivity.isUnmetered(), isFalse);

      Connectivity.mockUnmeteredStatus = null;
    });
  });

  group('isUnmeteredInterfaceName', () {
    test('recognizes Windows Wi-Fi and Ethernet adapter names', () {
      expect(connectivity_io.isUnmeteredInterfaceName('Wi-Fi'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('Wi-Fi 2'), isTrue);
      expect(
        connectivity_io.isUnmeteredInterfaceName('Wireless Network Connection'),
        isTrue,
      );
      expect(connectivity_io.isUnmeteredInterfaceName('Ethernet'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('Ethernet 2'), isTrue);
    });

    test('recognizes mobile and Unix Wi-Fi/Ethernet adapters', () {
      expect(connectivity_io.isUnmeteredInterfaceName('wlan0'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('wlp2s0'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('eth0'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('en0'), isTrue);
      expect(connectivity_io.isUnmeteredInterfaceName('enp3s0'), isTrue);
    });

    test('rejects cellular, VPN, loopback, and empty names', () {
      expect(connectivity_io.isUnmeteredInterfaceName('rmnet_data0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('ccmni0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('pdp0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('wwan0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('tun0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('lo'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('dummy0'), isFalse);
      expect(connectivity_io.isUnmeteredInterfaceName('   '), isFalse);
    });
  });
}
