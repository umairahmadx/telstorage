/*
 * File: backup_run_lease_test.dart
 * Description: Tests the cross-isolate backup run lease — claim, held-blocking,
 * stale reclamation, and owner-scoped release (F6).
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/services/backup_run_lease.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<String> leaseBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_lease_');
    Hive.init(tempDir.path);
    leaseBox = await Hive.openBox<String>(AppConstants.backupRunLeaseBox);
    await leaseBox.clear();
  });

  tearDown(() async {
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('backup run lease', () {
    test('a fresh lease can be claimed', () async {
      final lease = BackupRunLease(leaseBox);
      final now = DateTime(2026, 1, 1, 3);

      expect(await lease.claim('foreground', now), isTrue);
      expect(lease.holder, 'foreground');
    });

    test('a live foreign lease blocks a second claim', () async {
      final lease = BackupRunLease(leaseBox);
      final now = DateTime(2026, 1, 1, 3);

      expect(await lease.claim('foreground', now), isTrue);
      expect(
        await lease.claim('workmanager', now.add(const Duration(minutes: 1))),
        isFalse,
        reason: 'The background isolate must not start while foreground runs',
      );
      expect(lease.holder, 'foreground');
    });

    test('the same owner can re-claim its own lease', () async {
      final lease = BackupRunLease(leaseBox);
      final now = DateTime(2026, 1, 1, 3);

      expect(await lease.claim('foreground', now), isTrue);
      expect(
        await lease.claim('foreground', now.add(const Duration(minutes: 1))),
        isTrue,
      );
    });

    test('a stale lease is reclaimed by a new owner', () async {
      final lease = BackupRunLease(
        leaseBox,
        staleAfter: const Duration(minutes: 45),
      );
      final now = DateTime(2026, 1, 1, 3);
      expect(await lease.claim('dead-process', now), isTrue);

      final reclaimed = await lease.claim(
        'workmanager',
        now.add(const Duration(minutes: 46)),
      );
      expect(reclaimed, isTrue,
          reason: 'A crashed run must not lock out forever');
      expect(lease.holder, 'workmanager');
    });

    test('release only clears the caller\'s own lease', () async {
      final lease = BackupRunLease(leaseBox);
      final now = DateTime(2026, 1, 1, 3);
      await lease.claim('foreground', now);

      await lease.release('workmanager');
      expect(lease.holder, 'foreground',
          reason: 'A non-owner release must not free someone else\'s lease');

      await lease.release('foreground');
      expect(lease.holder, isNull);
    });

    test('refresh extends the lease so it does not go stale mid-run', () async {
      final lease = BackupRunLease(
        leaseBox,
        staleAfter: const Duration(minutes: 10),
      );
      final start = DateTime(2026, 1, 1, 3);
      await lease.claim('foreground', start);

      // Nine minutes in, refresh; at twelve minutes the lease is still live.
      await lease.refresh('foreground', start.add(const Duration(minutes: 9)));
      final held = await lease.claim(
        'workmanager',
        start.add(const Duration(minutes: 12)),
      );
      expect(held, isFalse);
    });
  });
}
