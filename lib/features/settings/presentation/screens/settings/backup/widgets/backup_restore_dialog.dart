/*
 * File: backup_restore_dialog.dart
 * Description: Confirmation sheet for restoring a backup source to the device.
 * Follows the app dialog conventions (AppColorsExtension tokens, rounded
 * surface, FilledButton confirm) and lets the user pick the conflict policy.
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/theme/app_theme.dart';

/// Result of the restore confirmation: the chosen policy, or null to cancel.
class RestoreDecision {
  /// Policy applied to files that already exist on the device.
  final DownloadConflictPolicy policy;

  /// Constructs a restore decision.
  const RestoreDecision(this.policy);
}

/// Shows the restore confirmation and returns the chosen policy, or null.
Future<RestoreDecision?> showBackupRestoreDialog(
  BuildContext context, {
  required String sourceName,
  required int fileCount,
  required double totalSizeMb,
}) {
  HapticFeedback.lightImpact();
  final colors = Theme.of(context).extension<AppColorsExtension>()!;
  final sizeText = _formatSize(totalSizeMb);

  return showDialog<RestoreDecision>(
    context: context,
    builder: (ctx) {
      var policy = DownloadConflictPolicy.keepBoth;
      return StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          backgroundColor: colors.bgSurface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Restore "$sourceName"?',
              style: TextStyle(
                  color: colors.textPrimary, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$fileCount file(s) · $sizeText will be restored to '
                'TelStorage/Backup/$sourceName on this device.',
                style: TextStyle(color: colors.textSecondary, fontSize: 14),
              ),
              const SizedBox(height: 16),
              Text('If a file already exists',
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              _policyOption(
                colors,
                ctx,
                value: DownloadConflictPolicy.keepBoth,
                group: policy,
                title: 'Keep both',
                subtitle: 'Adds a numbered copy; nothing existing is changed',
                onChanged: (v) => setState(() => policy = v),
              ),
              _policyOption(
                colors,
                ctx,
                value: DownloadConflictPolicy.overwrite,
                group: policy,
                title: 'Overwrite',
                subtitle: 'Replaces the existing file',
                onChanged: (v) => setState(() => policy = v),
              ),
              _policyOption(
                colors,
                ctx,
                value: DownloadConflictPolicy.skip,
                group: policy,
                title: 'Skip',
                subtitle: 'Leaves existing files untouched',
                onChanged: (v) => setState(() => policy = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                Navigator.pop(ctx);
              },
              child:
                  Text('Cancel', style: TextStyle(color: colors.textSecondary)),
            ),
            FilledButton(
              onPressed: () {
                HapticFeedback.mediumImpact();
                Navigator.pop(ctx, RestoreDecision(policy));
              },
              style: FilledButton.styleFrom(
                backgroundColor: colors.accentPrimary,
                foregroundColor: colors.bgPrimary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Restore',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    },
  );
}

/// One radio row for the conflict policy.
Widget _policyOption(
  AppColorsExtension colors,
  BuildContext ctx, {
  required DownloadConflictPolicy value,
  required DownloadConflictPolicy group,
  required String title,
  required String subtitle,
  required ValueChanged<DownloadConflictPolicy> onChanged,
}) {
  return RadioListTile<DownloadConflictPolicy>(
    value: value,
    // ignore: deprecated_member_use
    groupValue: group,
    // ignore: deprecated_member_use
    onChanged: (v) {
      if (v != null) onChanged(v);
    },
    dense: true,
    contentPadding: EdgeInsets.zero,
    activeColor: colors.accentPrimary,
    title:
        Text(title, style: TextStyle(color: colors.textPrimary, fontSize: 14)),
    subtitle: Text(subtitle,
        style: TextStyle(color: colors.textSecondary, fontSize: 12)),
  );
}

/// Formats megabytes into adaptive units.
String _formatSize(double mb) {
  final bytes = (mb * 1024 * 1024).round();
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
