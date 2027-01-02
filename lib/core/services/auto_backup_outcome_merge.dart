/*
 * File: auto_backup_outcome_merge.dart
 * Description: Shared aggregation of per-rule backup outcomes for foreground and background runs.
 */

import 'auto_backup_types.dart';

/// Combines per-rule outcomes into the run-level outcome.
///
/// A single rule keeps its exact outcome. With multiple rules, any failed rule
/// makes the overall run fail and require retry even when another rule
/// uploaded files, so failures are not hidden and the due flag stays armed.
BackupRunOutcome mergeBackupRunOutcomes(
  List<BackupRunOutcome> outcomes, {
  bool backfillComplete = false,
}) {
  if (outcomes.length == 1) return outcomes.first;

  var photos = 0;
  var videos = 0;
  var skipped = 0;
  var needsRetry = false;
  var anyRan = false;
  var anyFailed = false;
  var anyIneligible = false;
  final failedOutcomes = <BackupRunOutcome>[];

  for (final outcome in outcomes) {
    photos += outcome.uploadedPhotos;
    videos += outcome.uploadedVideos;
    skipped += outcome.skippedUnresolvable;
    needsRetry = needsRetry || outcome.needsRetry;
    anyRan = anyRan || outcome.status == BackupRunStatus.ran;
    anyFailed = anyFailed || outcome.status == BackupRunStatus.failed;
    anyIneligible =
        anyIneligible || outcome.status == BackupRunStatus.ineligible;
    if (outcome.status == BackupRunStatus.failed) {
      failedOutcomes.add(outcome);
    }
  }

  final status = anyFailed
      ? BackupRunStatus.failed
      : anyRan
          ? BackupRunStatus.ran
          : anyIneligible
              ? BackupRunStatus.ineligible
              : outcomes.first.status;

  final String label;
  if (anyFailed) {
    final failureSummary = failedOutcomes.length == 1
        ? failedOutcomes.first.label
        : '${failedOutcomes.length} rules failed';
    label = photos + videos > 0
        ? 'Backed up $photos photos, $videos videos; $failureSummary'
        : failureSummary;
  } else if (anyRan) {
    label = photos + videos > 0
        ? 'Backed up $photos photos, $videos videos'
        : 'Already up to date';
  } else {
    label = outcomes
        .firstWhere(
          (o) => o.status == status,
          orElse: () => outcomes.first,
        )
        .label;
  }

  return BackupRunOutcome(
    status: status,
    label: label,
    uploadedPhotos: photos,
    uploadedVideos: videos,
    skippedUnresolvable: skipped,
    backfillComplete: backfillComplete,
    needsRetry: needsRetry || anyFailed,
  );
}
