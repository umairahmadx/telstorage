/*
 * File: backup_screen.dart
 * Description: Auto-backup screen — a single uniform source list. Every source
 * (Camera included) is an ordinary row with live status, an enable switch, a
 * delete action, and the same expandable per-source settings.
 */

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/backup_permission_helper.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/core/utils/storage_permission_helper.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';
import 'package:telstorage/shared/widgets/dialogs/app_dialogs.dart';
import 'package:telstorage/shared/widgets/feedback/app_empty_state.dart';

import 'viewmodel/backup_sources_view_model.dart';
import 'widgets/backup_source_tile.dart';

/// Screen listing every auto-backup source with uniform controls.
class BackupScreen extends StatefulWidget {
  /// Optional injected view model (tests); created internally otherwise.
  final BackupSourcesViewModel? viewModel;

  /// Constructs BackupScreen.
  const BackupScreen({super.key, this.viewModel});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  /// View model shared by the list and the settings card.
  late final BackupSourcesViewModel _vm;

  /// Whether the internally created view model must be disposed.
  late final bool _ownsViewModel;

  /// Id of the source whose settings are expanded, if any.
  String? _expandedId;

  /// Prevents overlapping manual runs.
  bool _isBackingUp = false;

  /// Periodic tick re-evaluating time/network/charger-dependent status.
  int _statusRefreshToken = 0;
  Timer? _statusRefreshTimer;

  @override
  void initState() {
    super.initState();
    _ownsViewModel = widget.viewModel == null;
    _vm = widget.viewModel ?? BackupSourcesViewModel();
    _vm.addListener(_onVmChanged);
    _statusRefreshTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (mounted) setState(() => _statusRefreshToken++);
      },
    );
  }

  @override
  void dispose() {
    _statusRefreshTimer?.cancel();
    _vm.removeListener(_onVmChanged);
    if (_ownsViewModel) _vm.dispose();
    super.dispose();
  }

  /// Rebuilds when the rule list or run progress changes.
  void _onVmChanged() {
    if (mounted) setState(() {});
  }

  /// Shows a floating snackbar.
  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Persists a rule mutation and refreshes the surface.
  Future<void> _mutate(String id, void Function(BackupRule rule) change) async {
    final result = await _vm.rules.update(id, change);
    if (result.isFailure && mounted) {
      _showSnack(result.failureOrNull?.message ?? 'Could not update source');
    }
    if (mounted) setState(() {});
  }

  /// Toggles a rule after requesting the permissions it needs.
  Future<void> _toggleRule(BackupRule rule, bool value) async {
    await _mutate(rule.id, (r) => r.enabled = value);
    if (!value || !mounted) return;
    final granted = await BackupPermissionHelper.promptForRule(context, rule);
    if (!granted && mounted) {
      _showSnack(
        rule.isDirectory
            ? 'Allow "All files access" so the folder can be backed up.'
            : 'Allow access to photos and videos to run the backup.',
      );
    }
    if (mounted) setState(() {});
  }

  /// Removes a source after confirmation. Backed-up files are untouched.
  Future<void> _removeRule(BackupRule rule) async {
    final confirmed = await AppDialogs.showConfirm(
      context,
      title: 'Stop backing up "${rule.albumName}"?',
      message: 'New files will no longer be backed up from this source. '
          'Files already backed up stay in TelStorage.',
      confirmText: 'Remove',
      cancelText: 'Cancel',
    );
    if (confirmed != true) return;
    final result = await _vm.rules.remove(rule.id);
    if (result.isFailure && mounted) {
      _showSnack(result.failureOrNull?.message ?? 'Could not remove source');
    }
    if (mounted) setState(() {});
  }

  /// Shows the device-album picker and adds the chosen album.
  Future<void> _addAlbum() async {
    if (!PlatformSupport.supportsDeviceMediaLibrary) {
      _showSnack(
        'Device albums are not available on this platform. Add a folder instead.',
      );
      return;
    }
    final granted = await DeviceMediaScanner.requestPermission().catchError(
      (_) => true,
    );
    if (!granted || !mounted) {
      if (mounted) {
        _showSnack('Allow access to photos and videos to add an album.');
      }
      return;
    }
    final albums = await DeviceMediaScanner.loadAlbums();
    if (!mounted) return;
    final existing = _vm.sources
        .where((r) => !r.isDirectory)
        .map((r) => r.albumName.toLowerCase())
        .toSet();
    final candidates = albums
        .where(
          (a) =>
              !(a.pathEntity?.isAll ?? false) &&
              !existing.contains(a.name.toLowerCase()),
        )
        .toList();
    if (candidates.isEmpty) {
      _showSnack('No more device albums available to add.');
      return;
    }
    final selected = await showModalBottomSheet<MediaAlbum>(
      context: context,
      backgroundColor:
          Theme.of(context).extension<AppColorsExtension>()!.bgSurface,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Add a device album',
                style: TextStyle(
                  color: Theme.of(sheetContext)
                      .extension<AppColorsExtension>()!
                      .textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final album in candidates)
              ListTile(
                leading: const Icon(Icons.photo_album_outlined),
                title: Text(album.name),
                subtitle: Text('${album.mediaCount} item(s)'),
                onTap: () => Navigator.of(sheetContext).pop(album),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _addRuleAndPrompt(() => _vm.rules.addAlbum(selected.name));
  }

  /// Shows the folder picker and adds the chosen directory.
  Future<void> _addFolder() async {
    if (!PlatformSupport.supportsFolderUpload) {
      _showSnack('Folder backup is not available in the browser.');
      return;
    }
    final hasPermission = await StoragePermissionHelper.ensureStoragePermission(
      context,
    );
    if (!hasPermission || !mounted) return;
    final dirPath = await FilePicker.platform.getDirectoryPath();
    if (dirPath == null || dirPath.isEmpty || !mounted) return;
    await _addRuleAndPrompt(() => _vm.rules.addDirectory(dirPath));
  }

  /// Adds a source via [add], prompts for its permissions, and reports errors.
  Future<void> _addRuleAndPrompt(
    Future<Result<BackupRule>> Function() add,
  ) async {
    final result = await add();
    if (!mounted) return;
    final rule = result.dataOrNull;
    if (rule == null) {
      _showSnack(result.failureOrNull?.message ?? 'Could not add source');
      return;
    }
    _expandedId = rule.id;
    setState(() {});
    await BackupPermissionHelper.promptForRule(context, rule);
    if (mounted) setState(() {});
  }

  /// Runs the manual backup action and reports the outcome.
  Future<void> _backupNow() async {
    if (_isBackingUp) return;
    if (!_vm.anyEnabled) return;
    setState(() => _isBackingUp = true);
    final outcome = await _vm.backUpNow();
    if (!mounted) return;
    setState(() => _isBackingUp = false);
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_outcomeMessage(outcome)),
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            (outcome.status == BackupRunStatus.ran && !outcome.needsRetry)
                ? colors.brandPrimary
                : null,
      ),
    );
  }

  /// Maps a run outcome to user-facing copy.
  String _outcomeMessage(BackupRunOutcome outcome) {
    final backfillPending = _vm.backfillPending;
    switch (outcome.status) {
      case BackupRunStatus.ran:
        if (outcome.needsRetry && backfillPending) {
          return 'Backup batch completed with issues: ${outcome.label}. Tap again to retry.';
        }
        if (outcome.needsRetry) {
          return 'Some backup items need attention: ${outcome.label}. Tap again to retry.';
        }
        if (outcome.backfillComplete) {
          return 'Existing media has been backed up.';
        }
        if (backfillPending) {
          return 'Backup batch finished. Tap again to continue backing up existing media.';
        }
        return 'Backup started — continues in the background.';
      case BackupRunStatus.notDue:
        return 'Backup not due yet.';
      case BackupRunStatus.noRule:
        return 'No backup source enabled. Add a source or turn one on.';
      case BackupRunStatus.ineligible:
        if (outcome.label == 'Permission needed') {
          return 'Allow access to photos and videos to run the backup.';
        }
        if (outcome.label.contains('already running') ||
            outcome.label.contains('already in progress')) {
          return 'A backup is already running in the background.';
        }
        return 'Backup not eligible now (window, charging, or Wi‑Fi). '
            'Use "Back up now" to run immediately.';
      case BackupRunStatus.failed:
        return 'Backup failed: ${outcome.label}.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final sources = _vm.sources;

    return Scaffold(
      backgroundColor: colors.bgPrimary,
      appBar: AppBar(
        backgroundColor: colors.bgPrimary,
        elevation: 0,
        title: const Text('Auto Backup'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (sources.isEmpty)
            AppEmptyState(
              icon: Icons.cloud_upload_outlined,
              title: 'No backup sources',
              subtitle: PlatformSupport.supportsDeviceMediaLibrary
                  ? 'Add the Camera album or any device folder to back it up automatically.'
                  : PlatformSupport.supportsFolderUpload
                      ? 'Add a device folder to back it up automatically.'
                      : 'Auto backup sources can be added in the desktop or mobile apps.',
            ),
          for (final rule in sources) ...[
            BackupSourceTile(
              key: ValueKey(rule.id),
              rule: rule,
              viewModel: _vm,
              expanded: _expandedId == rule.id,
              onToggleExpanded: () => setState(() {
                _expandedId = _expandedId == rule.id ? null : rule.id;
              }),
              onEnabledChanged: (value) => _toggleRule(rule, value),
              onRemove: () => _removeRule(rule),
              onMutate: (change) => _mutate(rule.id, change),
              refreshToken: _statusRefreshToken,
            ),
            const SizedBox(height: 12),
          ],
          if (PlatformSupport.supportsDeviceMediaLibrary ||
              PlatformSupport.supportsFolderUpload)
            _addSourcesCard(colors),
          const SizedBox(height: 16),
          _progressCard(colors),
          if (PlatformSupport.supportsDeviceMediaLibrary ||
              PlatformSupport.supportsFolderUpload)
            _backupNowButton(colors),
        ],
      ),
    );
  }

  /// Card offering the two source kinds.
  Widget _addSourcesCard(AppColorsExtension colors) {
    return AppSurfaceCard(
      padding: const EdgeInsets.all(6),
      borderColor: colors.borderSubtle,
      child: Column(
        children: [
          if (PlatformSupport.supportsDeviceMediaLibrary)
            ListTile(
              leading: Icon(
                Icons.photo_album_outlined,
                color: colors.textPrimary,
              ),
              title: Text(
                'Add device album',
                style: TextStyle(color: colors.textPrimary, fontSize: 14),
              ),
              subtitle: Text(
                'Screenshots, WhatsApp, Downloads…',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              onTap: _addAlbum,
            ),
          if (PlatformSupport.supportsFolderUpload)
            ListTile(
              leading: Icon(
                Icons.create_new_folder_outlined,
                color: colors.textPrimary,
              ),
              title: Text(
                'Add device folder',
                style: TextStyle(color: colors.textPrimary, fontSize: 14),
              ),
              subtitle: Text(
                'Any folder, subfolders kept as folder-in-folder',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              onTap: _addFolder,
            ),
        ],
      ),
    );
  }

  /// Live run progress card, hidden when idle.
  Widget _progressCard(AppColorsExtension colors) {
    final progress = _vm.runProgress;
    if (progress == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AppSurfaceCard(
        padding: const EdgeInsets.all(18),
        borderColor: colors.borderSubtle,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              progress.label,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress.scanning ? null : progress.fraction,
              color: colors.brandPrimary,
              backgroundColor: colors.bgSurfaceInset,
            ),
            if (progress.currentFileName != null) ...[
              const SizedBox(height: 8),
              Text(
                progress.currentFileName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Single context-aware manual action.
  ///
  /// Stays tappable while a run is in progress so the scheduler can answer
  /// "already running" and the user gets explicit feedback.
  Widget _backupNowButton(AppColorsExtension colors) {
    return ElevatedButton(
      onPressed: _vm.anyEnabled && !_isBackingUp ? _backupNow : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: colors.brandPrimary,
        foregroundColor: colors.bgPrimary,
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
      child: Text(
        _isBackingUp || _vm.isRunInProgress
            ? 'Backup running…'
            : _vm.manualActionLabel,
      ),
    );
  }
}
