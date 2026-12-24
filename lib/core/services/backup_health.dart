/*
 * File: backup_health.dart
 * Description: Pure per-source backup health aggregate — file counts, cloud
 * size, last-run outcome, and skip breakdown — derived from the ledger, the
 * files index, and the persisted run counters on BackupRule.
 */

import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/file_record.dart';

/// Aggregated health of one backup source for the dashboard.
class BackupHealth {
  /// Ledger rows attributed to this source.
  final int backedUpFiles;

  /// Summed size of the cloud copies that still exist, in megabytes.
  final double backedUpSizeMb;

  /// When the last run finished; null when never run.
  final DateTime? lastRunAt;

  /// Machine-readable outcome of the last run, when recorded.
  final String? lastResult;

  /// Files uploaded successfully by the last run.
  final int lastUploadedCount;

  /// Assets skipped because they were already backed up.
  final int skippedKnown;

  /// Assets skipped by the backfill cutoff.
  final int skippedBackfill;

  /// Assets skipped as already present in the cloud.
  final int skippedCloudAdopted;

  /// Assets skipped for exceeding the per-run byte budget.
  final int skippedOversized;

  /// Assets excluded by the photos/videos toggles.
  final int skippedType;

  /// Assets whose metadata could not be read.
  final int skippedUnreadable;

  /// Uploads that failed during the last run.
  final int failedUploads;

  /// Constructs BackupHealth.
  const BackupHealth({
    this.backedUpFiles = 0,
    this.backedUpSizeMb = 0,
    this.lastRunAt,
    this.lastResult,
    this.lastUploadedCount = 0,
    this.skippedKnown = 0,
    this.skippedBackfill = 0,
    this.skippedCloudAdopted = 0,
    this.skippedOversized = 0,
    this.skippedType = 0,
    this.skippedUnreadable = 0,
    this.failedUploads = 0,
  });

  /// Whether a run has ever completed or failed.
  bool get hasRun => lastResult != null || lastRunAt != null;

  /// Total assets deliberately skipped by the last run (duplicates excluded
  /// from the "why" total are still counted; callers format the breakdown).
  int get skippedTotal =>
      skippedKnown +
      skippedBackfill +
      skippedCloudAdopted +
      skippedOversized +
      skippedType +
      skippedUnreadable;

  /// Whether the last run left something the user should notice.
  bool get hasIssues =>
      (lastResult == 'failed' ||
          lastResult == 'partial' ||
          lastResult == 'error') ||
      failedUploads > 0;

  /// Human-readable result label.
  String get resultLabel {
    switch (lastResult) {
      case 'completed':
        return 'Completed';
      case 'partial':
        return 'Completed with errors';
      case 'failed':
        return 'Failed';
      case 'error':
        return 'Failed';
      default:
        return hasRun ? 'Completed' : 'Never run';
    }
  }

  /// Human-readable size with adaptive units.
  String get sizeLabel {
    final bytes = (backedUpSizeMb * 1024 * 1024).round();
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Builds the health aggregate for [rule].
///
/// Ledger rows are scoped exactly like the planner scopes them: directory
/// rules by absolute source-path prefix, album rules by the destination
/// folder recorded on the row. Size is summed from cached [FileRecord] sizes
/// for copies that still exist; rows whose copy was deleted still count as
/// files but contribute no size.
BackupHealth backupHealthSummary({
  required BackupRule rule,
  required List<BackupLedgerEntry> ledger,
  required List<FileRecord> allFiles,
}) {
  final sizesByFileId = <String, double>{
    for (final file in allFiles) file.fileId: file.sizeMb,
  };

  var backedUpFiles = 0;
  var backedUpSizeMb = 0.0;
  for (final entry in ledger) {
    if (!_ledgerRowBelongsTo(entry, rule)) continue;
    backedUpFiles++;
    final destFileId = entry.destFileId;
    if (destFileId != null) {
      backedUpSizeMb += sizesByFileId[destFileId] ?? 0;
    }
  }

  return BackupHealth(
    backedUpFiles: backedUpFiles,
    backedUpSizeMb: backedUpSizeMb,
    lastRunAt: rule.lastRunAt,
    lastResult: rule.lastResult,
    lastUploadedCount: rule.lastUploadedCount,
    skippedKnown: rule.lastSkippedKnown,
    skippedBackfill: rule.lastSkippedBackfill,
    skippedCloudAdopted: rule.lastSkippedCloudAdopted,
    skippedOversized: rule.lastSkippedOversized,
    skippedType: rule.lastSkippedType,
    skippedUnreadable: rule.lastSkippedUnreadable,
    failedUploads: rule.lastFailedUploads,
  );
}

/// Whether a ledger row is attributed to [rule]'s source.
bool _ledgerRowBelongsTo(BackupLedgerEntry entry, BackupRule rule) {
  if (rule.isDirectory) {
    final rawSourcePath = rule.sourcePath?.trim();
    if (rawSourcePath == null || rawSourcePath.isEmpty) return false;
    final normalizedSourcePath = rawSourcePath.replaceAll('\\', '/');
    final sourcePath = normalizedSourcePath.endsWith('/')
        ? normalizedSourcePath.substring(0, normalizedSourcePath.length - 1)
        : normalizedSourcePath;
    if (sourcePath.isEmpty) return false;
    final assetId = entry.assetId.replaceAll('\\', '/');
    return assetId.startsWith('$sourcePath/') || assetId == sourcePath;
  }
  final albumFolderId = rule.albumFolderId;
  // Without a resolved destination there is nothing to scope by; report zero
  // rather than guessing from every ledger row.
  if (albumFolderId == null) return false;
  return entry.destFolderId == albumFolderId;
}

/// Formats [time] relative to [now] for the dashboard (e.g. `3 h ago`).
String formatRelativeTime(DateTime? time, DateTime now) {
  if (time == null) return 'never';
  final diff = now.difference(time);
  if (diff.isNegative || diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}
