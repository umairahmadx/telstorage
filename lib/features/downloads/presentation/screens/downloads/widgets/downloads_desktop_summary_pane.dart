/*
 * File: downloads_desktop_summary_pane.dart
 * Description: Supporting right-side summary pane for desktop Transfers displaying real queue counters and quick share links.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';
import '../viewmodel/downloads_view_model.dart';

/// Right supporting pane showing live queue counters and recent share links on desktop viewports.
class DownloadsDesktopSummaryPane extends StatelessWidget {
  /// Current transfer state.
  final TransferState state;

  /// Callback invoked to copy a share link URL to clipboard.
  final ValueChanged<String> onCopyUrl;

  /// Constructs DownloadsDesktopSummaryPane.
  const DownloadsDesktopSummaryPane({
    super.key,
    required this.state,
    required this.onCopyUrl,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final activeCount = state.activeTasks.where((t) => t.isActive).length;
    final completedDownloads =
        state.downloadJobs.where((j) => j.isComplete).length;
    final activeShares = state.shareJobs
        .where((s) => s.isComplete && s.shareUrl != null)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSurfaceCard(
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Queue Summary',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: activeCount > 0
                          ? colors.brandPrimary.withValues(alpha: 0.14)
                          : colors.bgSurfaceInset,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '$activeCount active',
                      style: TextStyle(
                        color: activeCount > 0
                            ? colors.brandPrimary
                            : colors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _metricRow(
                colors,
                label: 'Active Transfers',
                value: '$activeCount',
                accent:
                    activeCount > 0 ? colors.brandPrimary : colors.textPrimary,
              ),
              const SizedBox(height: 10),
              _metricRow(
                colors,
                label: 'Completed Downloads',
                value: '$completedDownloads',
                accent: colors.success,
              ),
              const SizedBox(height: 10),
              _metricRow(
                colors,
                label: 'Recent Uploads',
                value: '${state.uploadJobs.length}',
                accent: colors.textPrimary,
              ),
              const SizedBox(height: 10),
              _metricRow(
                colors,
                label: 'Active Share Links',
                value: '${activeShares.length}',
                accent: colors.brandPrimary,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        AppSurfaceCard(
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Quick Share Links',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              if (activeShares.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No active public links yet.',
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: 12,
                    ),
                  ),
                )
              else
                ...activeShares.take(3).map(
                      (job) => _QuickShareRow(
                        job: job,
                        onCopy: () => onCopyUrl(job.shareUrl!),
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }

  /// Renders a label/value row for queue counters.
  Widget _metricRow(
    AppColorsExtension colors, {
    required String label,
    required String value,
    required Color accent,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 13,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: accent,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Compact share link preview row with copy action button.
class _QuickShareRow extends StatelessWidget {
  /// Share job entity.
  final WebShareJob job;

  /// Callback to copy the link URL.
  final VoidCallback onCopy;

  /// Constructs _QuickShareRow.
  const _QuickShareRow({required this.job, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.bgSurfaceInset,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.link_rounded, color: colors.brandPrimary, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    job.name,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    job.shareUrl ?? '',
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Copy link',
              icon: Icon(
                Icons.copy_rounded,
                color: colors.textSecondary,
                size: 16,
              ),
              onPressed: onCopy,
            ),
          ],
        ),
      ),
    );
  }
}
