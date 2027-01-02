/*
 * File: backup_source_tile.dart
 * Description: One uniform row for every backup source — Camera included —
 * with live status, enable switch, delete action, and inline per-source
 * settings when expanded.
 */

import 'package:flutter/material.dart';

import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/backup_settings_cards.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/viewmodel/backup_sources_view_model.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/widgets/backup_health_section.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/widgets/backup_restore_dialog.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';

/// Uniform backup-source row shared by every source kind.
class BackupSourceTile extends StatefulWidget {
  /// The source this row renders.
  final BackupRule rule;

  /// Shared view model providing status and mutations.
  final BackupSourcesViewModel viewModel;

  /// Whether the per-source settings are expanded.
  final bool expanded;

  /// Toggles the expanded settings section.
  final VoidCallback onToggleExpanded;

  /// Enables or disables the source (after permission prompts).
  final ValueChanged<bool> onEnabledChanged;

  /// Removes the source after confirmation.
  final VoidCallback onRemove;

  /// Persists a settings mutation and refreshes the surface.
  final Future<void> Function(void Function(BackupRule rule) change) onMutate;

  /// Incremented by the parent when live status should be re-evaluated.
  final int refreshToken;

  /// Constructs a BackupSourceTile.
  const BackupSourceTile({
    super.key,
    required this.rule,
    required this.viewModel,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onEnabledChanged,
    required this.onRemove,
    required this.onMutate,
    this.refreshToken = 0,
  });

  @override
  State<BackupSourceTile> createState() => _BackupSourceTileState();
}

class _BackupSourceTileState extends State<BackupSourceTile> {
  /// Cached status so the row does not refetch on every frame.
  Future<String>? _status;

  /// Fingerprint of the rule fields the status depends on; a change refetches.
  String? _statusKey;

  @override
  void initState() {
    super.initState();
    _statusKey = _keyFor(widget.rule);
    _status = widget.viewModel.statusFor(widget.rule);
  }

  @override
  void didUpdateWidget(covariant BackupSourceTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_statusKey != _keyFor(widget.rule)) {
      _statusKey = _keyFor(widget.rule);
      _status = widget.viewModel.statusFor(widget.rule);
    }
  }

  /// Fields that invalidate the cached status line.
  String _keyFor(BackupRule rule) {
    final progress = widget.viewModel.runProgress;
    return [
      rule.enabled,
      rule.wifiOnly,
      rule.chargingOnly,
      rule.windowStartMinutes,
      rule.windowEndMinutes,
      rule.lastResult,
      rule.lastUploadedCount,
      widget.viewModel.isRunInProgress,
      progress?.completed,
      progress?.total,
      widget.refreshToken,
    ].join('|');
  }

  /// Refreshes the cached status line.
  void _refreshStatus() {
    setState(() {
      _statusKey = _keyFor(widget.rule);
      _status = widget.viewModel.statusFor(widget.rule);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final rule = widget.rule;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSurfaceCard(
          padding: const EdgeInsets.all(16),
          borderColor: colors.borderSubtle,
          onTap: widget.onToggleExpanded,
          child: Row(
            children: [
              Icon(
                rule.isDirectory
                    ? Icons.folder_outlined
                    : Icons.photo_album_outlined,
                color: colors.textSecondary,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rule.albumName,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      rule.isDirectory
                          ? '${rule.sourcePath}${rule.mirrorsSubfolders ? ' · incl. subfolders' : ''}'
                          : 'Device album',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    FutureBuilder<String>(
                      future: _status,
                      builder: (context, snapshot) => Text(
                        snapshot.data ?? (rule.enabled ? 'Checking…' : 'Off'),
                        style:
                            TextStyle(color: colors.textTertiary, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                color: colors.textTertiary,
                tooltip: 'Remove source',
                onPressed: widget.onRemove,
              ),
              Switch(
                value: rule.enabled,
                onChanged: widget.onEnabledChanged,
                activeThumbColor: colors.brandPrimary,
              ),
            ],
          ),
        ),
        if (widget.expanded)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: Column(
              children: [
                BackupHealthSection(
                  health: widget.viewModel.healthFor(rule),
                  now: DateTime.now(),
                ),
                const SizedBox(height: 16),
                _restoreCard(colors),
                const SizedBox(height: 16),
                BackupSettingsCards(
                  rule: rule,
                  onMutate: (change) async {
                    await widget.onMutate(change);
                    if (mounted) _refreshStatus();
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Action card restoring this source's backup to the device.
  Widget _restoreCard(AppColorsExtension colors) {
    final rule = widget.rule;
    return AppSurfaceCard(
      padding: const EdgeInsets.all(6),
      borderColor: colors.borderSubtle,
      child: ListTile(
        leading: Icon(Icons.restore_outlined, color: colors.textPrimary),
        title: Text('Restore to device',
            style: TextStyle(color: colors.textPrimary, fontSize: 14)),
        subtitle: Text(
            'Copy this backup back to TelStorage/Backup/${rule.albumName}',
            style: TextStyle(color: colors.textSecondary, fontSize: 12)),
        trailing: Icon(Icons.chevron_right, color: colors.textTertiary),
        onTap: () => _startRestore(rule),
      ),
    );
  }

  /// Shows the restore confirmation and enqueues the restore.
  Future<void> _startRestore(BackupRule rule) async {
    final plan = await widget.viewModel.planRestoreFor(rule);
    if (!mounted) return;
    if (plan == null || plan.totalFiles == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No backup found for "${rule.albumName}" yet.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final decision = await showBackupRestoreDialog(
      context,
      sourceName: rule.albumName,
      fileCount: plan.totalFiles,
      totalSizeMb: plan.totalSizeMb,
    );
    if (decision == null || !mounted) return;
    final result = await widget.viewModel.restoreSource(
      rule,
      policy: decision.policy,
    );
    if (!mounted) return;
    final message = result.fold(
      (summary) => 'Restoring ${summary.enqueued} file(s)… '
          'Follow progress in Downloads.',
      (failure) => failure.message,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }
}
