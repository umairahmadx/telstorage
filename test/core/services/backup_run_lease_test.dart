/*
 * File: backup_run_lease_test.dart
 * Description: Tests the cross-isolate backup run lease — claim, held-blocking,
 * stale reclamation, and owner-scoped release (F6).
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/services/backup_run_lease.dart';

class _InterleavingLeaseBox extends Fake implements Box<String> {
  final Map<String, String> stored = {};
  final List<String> writes = [];
  Future<void> Function()? onOwnerDelete;

  @override
  String? get(dynamic key, {String? defaultValue}) =>
      stored[key.toString()] ?? defaultValue;

  @override
  Future<void> put(dynamic key, String value) async {
    writes.add(key.toString());
    stored[key.toString()] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    final name = key.toString();
    stored.remove(name);
    if (name == AppConstants.backupRunLeaseOwnerKey) {
      final hook = onOwnerDelete;
      if (hook != null) await hook();
    }
  }
}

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

    test('a future lease timestamp is not reclaimed after the clock moves back',
        () async {
      final lease = BackupRunLease(
        leaseBox,
        staleAfter: const Duration(minutes: 45),
      );
      final now = DateTime(2026, 1, 1, 3);
      expect(await lease.claim('foreground', now), isTrue);

      final claimed = await lease.claim(
        'workmanager',
        now.subtract(const Duration(minutes: 46)),
      );
      expect(
        claimed,
        isFalse,
        reason: 'A backwards clock must not make a live lease look stale',
      );
      expect(lease.holder, 'foreground');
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

    test('release does not delete a new owner timestamp claimed mid-release',
        () async {
      final box = _InterleavingLeaseBox();
      final lease = BackupRunLease(box);
      final now = DateTime(2026, 1, 1, 3);
      await lease.claim(foregroundRunOwner, now);
      final ownerDeleteStarted = Completer<void>();
      final allowRelease = Completer<void>();
      box.onOwnerDelete = () async {
        if (!ownerDeleteStarted.isCompleted) ownerDeleteStarted.complete();
        await allowRelease.future;
      };

      final releaseFuture = lease.release(foregroundRunOwner);
      await ownerDeleteStarted.future;

      // The background isolate claims after the owner key clears but before
      // the foreground release call returns.
      final newAt = now.add(const Duration(minutes: 5));
      await box.put(AppConstants.backupRunLeaseOwnerKey, backgroundRunOwner);
      await box.put(
        AppConstants.backupRunLeaseAtKey,
        '${newAt.millisecondsSinceEpoch}',
      );
      allowRelease.complete();
      await releaseFuture;

      expect(box.stored[AppConstants.backupRunLeaseOwnerKey],
          equals(backgroundRunOwner));
      expect(
        box.stored[AppConstants.backupRunLeaseAtKey],
        equals('${newAt.millisecondsSinceEpoch}'),
        reason: 'Old release must not erase the new owner timestamp',
      );
    });

    test('claim writes timestamp before owner', () async {
      final box = _InterleavingLeaseBox();
      final lease = BackupRunLease(box);
      await lease.claim(foregroundRunOwner, DateTime(2026, 1, 1, 3));

      expect(
        box.writes,
        equals([
          AppConstants.backupRunLeaseAtKey,
          AppConstants.backupRunLeaseOwnerKey,
        ]),
      );
    });

    test('heartbeat refreshes the lease while the run is active', () async {
      final lease = BackupRunLease(
        leaseBox,
        staleAfter: const Duration(minutes: 10),
      );
      var clock = DateTime(2026, 1, 1, 3);
      await lease.claim('foreground', clock);
      final heartbeat = lease.startHeartbeat(
        'foreground',
        now: () => clock,
        interval: const Duration(milliseconds: 20),
      );
      try {
        clock = clock.add(const Duration(minutes: 8));
        for (var i = 0; i < 100 && lease.claimedAt != clock; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(lease.claimedAt, equals(clock));

        final refreshedAt = lease.claimedAt!;
        final blocked = await lease.claim(
          'workmanager',
          refreshedAt.add(const Duration(minutes: 5)),
        );
        expect(blocked, isFalse);
      } finally {
        heartbeat.cancel();
      }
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
