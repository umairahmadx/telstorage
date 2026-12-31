/*
 * File: temp_export_cleanup_test.dart
 * Description: Regression tests for pruning stale QR-code export temp files.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/temp_export_cleanup.dart';

void main() {
  test('pruneStaleQrExports removes only old QR export PNGs', () async {
    final tempDir = Directory.systemTemp.createTempSync('qr_export_cleanup_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final now = DateTime(2026, 12, 31, 12);
    final stale = File('${tempDir.path}/telstorage_qr_old.png')
      ..writeAsBytesSync([1, 2, 3]);
    stale.setLastModifiedSync(now.subtract(const Duration(hours: 2)));
    final fresh = File('${tempDir.path}/telstorage_qr_new.png')
      ..writeAsBytesSync([4, 5, 6]);
    fresh.setLastModifiedSync(now.subtract(const Duration(minutes: 5)));
    final unrelated = File('${tempDir.path}/other_old.png')
      ..writeAsBytesSync([7, 8, 9]);
    unrelated.setLastModifiedSync(now.subtract(const Duration(days: 2)));
    final nonPng = File('${tempDir.path}/telstorage_qr_old.txt')
      ..writeAsBytesSync([10]);
    nonPng.setLastModifiedSync(now.subtract(const Duration(hours: 2)));

    await pruneStaleQrExports(tempDir, now: now);

    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(unrelated.existsSync(), isTrue);
    expect(nonPng.existsSync(), isTrue);
  });
}
