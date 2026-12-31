/*
 * File: backup_run_lease.dart
 * Description: Cross-isolate mutual exclusion for backup runs (F6). The
 * foreground app and the WorkManager isolate both claim the same lease before
 * scanning, so only one backup pass proceeds at a time.
 */

import 'dart:async';

import 'package:hive/hive.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/utils/app_logger.dart';

/// Owner identifier for a run started from the app's main isolate.
const String foregroundRunOwner = 'foreground';

/// Owner identifier for a run started by the WorkManager isolate.
const String backgroundRunOwner = 'workmanager';

/// A best-effort cross-isolate lease held for the duration of one backup run.
///
/// Hive has no compare-and-swap, so claiming is read-verify-write: a claim
/// only wins when the lease is free (or stale, or already held by the same
/// owner) and a confirming re-read still shows this owner. Two isolates can in
/// principle claim within the same few milliseconds; SHA-256 dedupe and ledger
/// adoption remain the backstop for that residual race.
class BackupRunLease {
  /// Shared lease box, opened in both isolates.
  final Box<String> _box;

  /// How long a lease may sit unrefreshed before another owner may reclaim it
  /// (covers a crashed or killed run).
  final Duration staleAfter;

  /// Constructs a lease over [box] with a 45-minute stale ceiling.
  BackupRunLease(this._box, {this.staleAfter = const Duration(minutes: 45)});

  /// The current owner id, or null when no lease is held.
  String? get holder => _box.get(AppConstants.backupRunLeaseOwnerKey);

  /// The claim timestamp, or null when no lease is held.
  DateTime? get claimedAt {
    if (holder == null) return null;
    final ms = int.tryParse(_box.get(AppConstants.backupRunLeaseAtKey) ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Whether [owner] may claim the lease at [now].
  bool isFreeFor(String owner, DateTime now) {
    final current = holder;
    if (current == null || current == owner) return true;
    final at = claimedAt;
    if (at == null) return true;
    // A timestamp in the future (clock moved backwards) is still an active
    // lease; only a claim older than [staleAfter] may be reclaimed.
    return now.difference(at) > staleAfter;
  }

  /// Attempts to claim the lease for [owner] at [now].
  ///
  /// Returns true when this owner now holds the lease. Returns false when a
  /// live lease is held by another owner.
  Future<bool> claim(String owner, DateTime now) async {
    if (!isFreeFor(owner, now)) return false;
    await _write(owner, now);
    // Confirm no other isolate overwrote us in the meantime.
    return holder == owner;
  }

  /// Extends [owner]'s lease so a long run does not appear stale.
  ///
  /// No-op when [owner] is not the current holder.
  Future<void> refresh(String owner, DateTime now) async {
    if (holder != owner) return;
    await _write(owner, now);
  }

  /// Starts a periodic heartbeat that refreshes [owner]'s lease timestamp.
  ///
  /// The heartbeat runs every third of [staleAfter] by default so a long run
  /// does not appear stale to another isolate. Cancel the returned timer when
  /// the run finishes.
  Timer startHeartbeat(
    String owner, {
    DateTime Function()? now,
    Duration? interval,
  }) {
    var every =
        interval ?? Duration(milliseconds: staleAfter.inMilliseconds ~/ 3);
    if (every <= Duration.zero) every = const Duration(seconds: 1);
    final clock = now ?? DateTime.now;
    return Timer.periodic(every, (_) {
      if (holder != owner) return;
      unawaited(refresh(owner, clock()).catchError((Object e) {
        AppLogger.w('Backup lease heartbeat failed: $e', tag: 'BackupLease');
      }));
    });
  }

  /// Releases the lease only when [owner] is the current holder.
  ///
  /// Only the owner key is cleared; a stale timestamp is ignored while no
  /// owner is recorded, and deleting it after yielding could erase a new
  /// owner's timestamp written during the release.
  Future<void> release(String owner) async {
    if (holder != owner) return;
    await _box.delete(AppConstants.backupRunLeaseOwnerKey);
  }

  /// Writes the timestamp before the owner so another isolate never observes a
  /// freshly claimed owner paired with an old, apparently-stale timestamp.
  Future<void> _write(String owner, DateTime now) async {
    await _box.put(
      AppConstants.backupRunLeaseAtKey,
      '${now.millisecondsSinceEpoch}',
    );
    await _box.put(AppConstants.backupRunLeaseOwnerKey, owner);
  }
}
