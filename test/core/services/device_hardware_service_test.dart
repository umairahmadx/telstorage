/*
 * File: device_hardware_service_test.dart
 * Description: Regression test verifying the software brightness fallback starts at full brightness instead of dimming video playback.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/device_hardware_service.dart';

void main() {
  test('software brightness fallback defaults to full brightness', () {
    expect(DeviceHardwareService.instance.currentBrightness, equals(1.0));
  });
}
