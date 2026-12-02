/*
 * File: backup_run_stats.dart
 * Description: Persists the run outcome and skip breakdown on a BackupRule so
 * the health dashboard can report what the last run did. Extracted from
 * AutoBackupService to keep that service within the 500-line limit.
 */

import 'package:telstorage/core/models/backup_rule.dart';

/// Stamps [rule] with the outcome of one run.
///
/// [completed] and [failed] decide the result string: `completed` when every
/// planned upload succeeded (or nothing was planned), `partial` when some
/// succeeded and some failed or the batch was capped, `failed` when every
/// upload failed. The skip counters are copied straight from the engine plan.
void stampRunStats(
  BackupRule rule, {
  required DateTime now,
  required int completed,
  required int failed,
  required int skippedKnown,
  required int skippedBackfill,
  required int skippedCloudAdopted,
  required int skippedOversized,
  required int skippedType,
  required int skippedUnreadable,
  required bool planCapped,
}) {
  rule.lastRunAt = now;
  rule.lastUploadedCount = completed;
  rule.lastSkippedKnown = skippedKnown;
  rule.lastSkippedBackfill = skippedBackfill;
  rule.lastSkippedCloudAdopted = skippedCloudAdopted;
  rule.lastSkippedOversized = skippedOversized;
  rule.lastSkippedType = skippedType;
  rule.lastSkippedUnreadable = skippedUnreadable;
  rule.lastFailedUploads = failed;

  if (failed == 0) {
    // A capped plan means this batch was not the last one; reporting it as a
    // clean completion would make the dashboard read "up to date" while work
    // remains.
    rule.lastResult = planCapped ? 'partial' : 'completed';
  } else {
    rule.lastResult = completed == 0 ? 'failed' : 'partial';
  }
}
