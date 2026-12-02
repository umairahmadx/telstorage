/*
 * File: settings_backup_card.dart
 * Description: Settings card summarizing all auto-backup sources with an
 * aggregate status line and a master switch that governs every source.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/backup_screen.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/viewmodel/backup_sources_view_model.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';

/// Card component rendering the auto-backup summary and master switch.
class SettingsBackupCard extends StatefulWidget {
  /// Optional permission checker used to read the current media access state.
  final Future<bool> Function()? permissionChecker;

  /// Optional network checker used to read the current unmetered state.
  final Future<bool> Function()? unmeteredChecker;

  /// Optional network checker used to read whether any route is available.
  final Future<bool> Function()? connectionChecker;

  /// Optional battery checker used to read the current charging state.
  final Future<bool> Function()? chargingChecker;

  /// Optional injected view model (tests); created internally otherwise.
  final BackupSourcesViewModel? viewModel;

  /// Whether to schedule periodic status refreshes (disabled in widget tests).
  final bool enablePolling;

  /// Constructs SettingsBackupCard.
  const SettingsBackupCard({
    super.key,
    this.permissionChecker,
    this.unmeteredChecker,
    this.connectionChecker,
    this.chargingChecker,
    this.viewModel,
    this.enablePolling = true,
  });

  @override
  State<SettingsBackupCard> createState() => _SettingsBackupCardState();
}

class _SettingsBackupCardState extends State<SettingsBackupCard>
    with WidgetsBindingObserver {
  /// View model providing the uniform source list and status.
  late final BackupSourcesViewModel _vm;

  /// Whether the internally created view model must be disposed.
  late final bool _ownsViewModel;

  /// Cached aggregate status line.
  Future<String>? _statusFuture;

  /// Timer refreshing the status while the app is foregrounded.
  Timer? _statusRefreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsViewModel = widget.viewModel == null;
    _vm = widget.viewModel ??
        BackupSourcesViewModel(
          probes: BackupStatusProbes(
            permissionChecker: widget.permissionChecker ??
                BackupStatusProbes.defaultPermission,
            connectionChecker: widget.connectionChecker ??
                BackupStatusProbes.defaultConnection,
            unmeteredChecker:
                widget.unmeteredChecker ?? BackupStatusProbes.defaultUnmetered,
            chargingChecker:
                widget.chargingChecker ?? BackupStatusProbes.defaultCharging,
          ),
        );
    _vm.addListener(_refreshStatus);
    if (widget.enablePolling) {
      _statusRefreshTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _refreshStatus(),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vm.removeListener(_refreshStatus);
    if (_ownsViewModel) _vm.dispose();
    _statusRefreshTimer?.cancel();
    super.dispose();
  }

  /// Invalidates the cached status and rebuilds.
  void _refreshStatus() {
    if (!mounted) return;
    setState(() => _statusFuture = null);
  }

  /// Whether the rules box is open in this isolate.
  bool get _boxOpen => Hive.isBoxOpen(AppConstants.backupRulesBox);

  /// Lazily computes (and caches) the aggregate status line.
  Future<String> _statusLine() {
    return _statusFuture ??= _vm.aggregateStatus();
  }

  /// Enables or disables every source from the master switch.
  ///
  /// Per-source permission prompts are issued from the Backup screen, where
  /// each source is visible; the aggregate toggle only flips state.
  Future<void> _toggle(bool value) async {
    await _vm.setAllEnabled(value);
    if (mounted) _refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    if (!_boxOpen) return const SizedBox.shrink();
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    return ValueListenableBuilder<Box<BackupRule>>(
      valueListenable: Hive.box<BackupRule>(AppConstants.backupRulesBox)
          .listenable(),
      builder: (context, box, _) {
        final sources = _vm.sources;
        final enabled = sources.where((rule) => rule.enabled).length;
        return AppSurfaceCard(
          onTap: () async {
            await Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(builder: (_) => const BackupScreen()),
            );
            if (mounted) _refreshStatus();
          },
          padding: const EdgeInsets.all(18),
          borderColor: colors.borderSubtle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.bgSurfaceInset,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.cloud_upload_outlined,
                        color: colors.textPrimary, size: 22),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Auto Backup',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        FutureBuilder<String>(
                          future: _statusLine(),
                          initialData:
                              enabled > 0 ? 'Checking backup status…' : 'Off',
                          builder: (context, snapshot) => Text(
                            snapshot.data ?? 'Checking backup status…',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: enabled > 0,
                    onChanged: _toggle,
                    activeThumbColor: colors.brandPrimary,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                sources.isEmpty
                    ? 'No sources yet — open Auto Backup to add the Camera '
                        'album or a device folder.'
                    : '$enabled of ${sources.length} source(s) on · '
                        'Backups go to root/Backup/<source>.',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
