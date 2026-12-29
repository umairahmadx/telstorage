/*
 * File: backup_rules_service.dart
 * Description: Single owner of the auto-backup source lifecycle — one-shot
 * default Camera seeding, album/folder creation with duplicate rejection,
 * removal, mutation, and aggregate queries. Every backup UI surface consumes
 * this service so no widget special-cases a rule id.
 */

import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;

import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/backup_rule_persistence.dart';
import 'package:telstorage/core/utils/platform_support.dart';

/// Owns creation, deletion, and mutation of [BackupRule] sources.
///
/// The rules box is the single source of truth; this service is the only
/// writer. Seeding of the default Camera source is one-shot and tracked by a
/// marker in the scheduler state box, so a deliberately deleted Camera source
/// is never recreated.
class BackupRulesService {
  /// Rule id of the seeded default Camera source.
  static const String defaultCameraId = 'camera';

  /// Marker key recording that default sources were seeded once.
  static const String seededMarkerKey = 'backup_sources_seeded';

  /// Rules box holding every backup source.
  final Box<BackupRule>? _rulesBox;

  /// State box holding the one-shot seeding marker.
  final Box<bool>? _stateBox;

  /// Constructs the service with injectable boxes for tests.
  BackupRulesService({Box<BackupRule>? rulesBox, Box<bool>? stateBox})
      : _rulesBox = rulesBox,
        _stateBox = stateBox;

  /// Resolves the rules box (opened in main.dart).
  Box<BackupRule> get _rules =>
      _rulesBox ?? Hive.box<BackupRule>(AppConstants.backupRulesBox);

  /// Resolves the scheduler state box (opened in main.dart).
  Box<bool> get _state =>
      _stateBox ?? Hive.box<bool>(AppConstants.autoBackupStateBox);

  /// Whether both backing boxes are open in this isolate.
  ///
  /// Screens are built only after startup opens the boxes, but a defensive
  /// read keeps a transient startup order from crashing the UI.
  bool get isReady {
    try {
      final rules =
          _rulesBox ?? Hive.box<BackupRule>(AppConstants.backupRulesBox);
      final state =
          _stateBox ?? Hive.box<bool>(AppConstants.autoBackupStateBox);
      return rules.isOpen && state.isOpen;
    } catch (_) {
      return false;
    }
  }

  /// Whether the one-shot source seeding has already happened.
  bool get hasSeededSources =>
      _state.get(seededMarkerKey, defaultValue: false) ?? false;

  /// Every backup source, Camera included, in insertion order.
  List<BackupRule> list() => _rules.values.toList();

  /// The seeded Camera source when it exists.
  BackupRule? defaultCamera() => _rules.get(defaultCameraId);

  /// Whether at least one source is enabled.
  bool atLeastOneEnabled() => _rules.values.any((rule) => rule.enabled);

  /// Count of enabled sources.
  int enabledCount() => _rules.values.where((rule) => rule.enabled).length;

  /// Seeds the default Camera source exactly once.
  ///
  /// A user who deletes that source keeps it deleted: the marker survives the
  /// deletion, so this never resurrects it on a later screen open.
  Future<void> seedDefaultSources() async {
    if (!isReady) return;
    if (hasSeededSources) return;
    if (PlatformSupport.supportsDeviceMediaLibrary &&
        _rules.get(defaultCameraId) == null) {
      await _rules.put(
        defaultCameraId,
        BackupRule(
          id: defaultCameraId,
          albumName: 'Camera',
          createdAt: DateTime.now(),
        ),
      );
    }
    await _state.put(seededMarkerKey, true);
  }

  /// Adds a MediaStore album source.
  ///
  /// Rejects a case-insensitive duplicate name so two rules never target the
  /// same album.
  Future<Result<BackupRule>> addAlbum(String albumName) async {
    final name = albumName.trim();
    if (name.isEmpty) {
      return const Failure(UnknownFailure('Album name is empty'));
    }
    final lower = name.toLowerCase();
    for (final rule in _rules.values) {
      if (!rule.isDirectory && rule.albumName.toLowerCase() == lower) {
        return const Failure(UnknownFailure('This album is already added'));
      }
    }
    final rule = BackupRule(
      id: 'album:$name',
      albumName: name,
      enabled: true,
      createdAt: DateTime.now(),
    );
    await _rules.put(rule.id, rule);
    return Success(rule);
  }

  /// Adds a device folder source, normalizing separators to forward slashes.
  ///
  /// Directory rule ids are the normalized absolute path, which makes the
  /// duplicate check exact.
  Future<Result<BackupRule>> addDirectory(String directoryPath) async {
    final trimmed = directoryPath.trim();
    if (trimmed.isEmpty) {
      return const Failure(UnknownFailure('Folder path is empty'));
    }
    final normalized = p.normalize(trimmed).replaceAll('\\', '/');
    if (normalized.isEmpty) {
      return const Failure(UnknownFailure('Folder path is empty'));
    }
    final id = 'dir:$normalized';
    if (_rules.get(id) != null) {
      return const Failure(UnknownFailure('This folder is already added'));
    }
    final name = p.basename(normalized);
    final rule = BackupRule(
      id: id,
      albumName: name.isEmpty ? 'Folder' : name,
      enabled: true,
      createdAt: DateTime.now(),
      kind: 'directory',
      sourcePath: normalized,
      includeSubfolders: true,
    );
    await _rules.put(rule.id, rule);
    return Success(rule);
  }

  /// Removes a source. Files already backed up are never touched.
  Future<Result<void>> remove(String id) async {
    final rule = _rules.get(id);
    if (rule == null) {
      return const Failure(NotFoundFailure('Source not found'));
    }
    await _rules.delete(id);
    return const Success(null);
  }

  /// Applies [change] to a source and persists it.
  ///
  /// Returns a failure when the source no longer exists (e.g. removed from
  /// another surface while the settings sheet was open).
  Future<Result<void>> update(
    String id,
    void Function(BackupRule rule) change,
  ) async {
    final rule = _rules.get(id);
    if (rule == null) {
      return const Failure(NotFoundFailure('Source not found'));
    }
    change(rule);
    await saveBackupRuleIfPresent(rule);
    return const Success(null);
  }

  /// Enables or disables every source in one write pass.
  Future<void> setAllEnabled(bool enabled) async {
    for (final rule in _rules.values) {
      if (rule.enabled == enabled) continue;
      rule.enabled = enabled;
      await saveBackupRuleIfPresent(rule);
    }
  }
}
