/*
 * File: backup_health_section.dart
 * Description: Dashboard section rendered inside an expanded backup source —
 * backed-up totals, last run outcome and time, and the skip/failure
 * breakdown the engine recorded.
 */

import 'package:flutter/material.dart';

import 'package:telstorage/core/services/backup_health.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';

/// Health summary for one backup source.
class BackupHealthSection extends StatelessWidget {
  /// Aggregated health data for the source.
  final BackupHealth health;

  /// Clock used for relative time formatting (injectable for tests).
  final DateTime now;

  /// Constructs BackupHealthSection.
  const BackupHealthSection({
    super.key,
    required this.health,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final issueColor = health.hasIssues ? colors.accentPrimary : null;
    return AppSurfaceCard(
      padding: const EdgeInsets.all(18),
      borderColor: colors.borderSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Backup health',
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(
            '${health.backedUpFiles} file(s) backed up · '
            '${health.sizeLabel} in TelStorage',
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            health.hasRun
                ? 'Last run ${formatRelativeTime(health.lastRunAt, now)} · '
                    '${health.resultLabel}'
                : 'Never run yet',
            style: TextStyle(
              color: issueColor ?? colors.textSecondary,
              fontSize: 13,
              fontWeight: health.hasIssues ? FontWeight.w600 : null,
            ),
          ),
          if (health.failedUploads > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${health.failedUploads} upload(s) failed',
              style: TextStyle(
                color: issueColor ?? colors.textSecondary,
                fontSize: 13,
              ),
            ),
          ],
          if (health.skippedTotal > 0) ...[
            const SizedBox(height: 4),
            Text(
              _skipBreakdown(),
              style: TextStyle(color: colors.textTertiary, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  /// Compact "N skipped (a duplicates, b unreadable)" breakdown.
  String _skipBreakdown() {
    final parts = <String>[];
    final duplicates = health.skippedKnown + health.skippedCloudAdopted;
    if (duplicates > 0) parts.add('$duplicates duplicate(s)');
    if (health.skippedBackfill > 0) {
      parts.add('${health.skippedBackfill} before backup started');
    }
    if (health.skippedOversized > 0) {
      parts.add('${health.skippedOversized} too large');
    }
    if (health.skippedType > 0) {
      parts.add('${health.skippedType} filtered by type');
    }
    if (health.skippedUnreadable > 0) {
      parts.add('${health.skippedUnreadable} unreadable');
    }
    if (parts.isEmpty) return '${health.skippedTotal} skipped';
    return '${health.skippedTotal} skipped (${parts.join(', ')})';
  }
}
