/*
 * File: backup_restore_service.dart
 * Description: Restore-from-backup orchestration — resolves a backup source's
 * folder, plans its descendant tree, and enqueues downloads that mirror the
 * backup layout under a dedicated restore folder. Pure planning over injected
 * seams so it is testable without a device.
 */

import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/utils/app_logger.dart';

/// Enqueue sink matching DownloadQueueService.enqueueDownload.
typedef RestoreEnqueue = Future<void> Function(
  FileRecord file, {
  String? subpath,
  DownloadConflictPolicy policy,
});

/// Conflict probe matching DownloadQueueService.checkFileConflict.
typedef RestoreConflictCheck = Future<bool> Function(
  String fileId, {
  String? subpath,
});

/// One restore plan: the files to download and their aggregate size.
class BackupRestorePlan {
  /// Files and their tree-relative subpaths, ordered root-first.
  final List<FolderFileItem> items;

  /// Total files to restore.
  final int totalFiles;

  /// Total size in megabytes.
  final double totalSizeMb;

  /// Constructs a plan.
  const BackupRestorePlan({
    required this.items,
    required this.totalFiles,
    required this.totalSizeMb,
  });
}

/// Summary of an executed restore.
class BackupRestoreSummary {
  /// Files enqueued for download.
  final int enqueued;

  /// Files skipped because they already existed.
  final int skipped;

  /// Total files considered.
  final int total;

  /// Constructs a summary.
  const BackupRestoreSummary({
    required this.enqueued,
    required this.skipped,
    required this.total,
  });
}

/// Resolves the backup source folder id for [rule], or null when absent.
///
/// Prefers the id cached on the rule; otherwise matches the sanitized source
/// name to a direct child of the root `Backup` folder. Never creates folders.
String? resolveBackupSourceFolder({
  required BackupRule rule,
  required List<FolderRecord> allFolders,
}) {
  final cached = rule.albumFolderId;
  if (cached != null && allFolders.any((f) => f.id == cached)) {
    return cached;
  }
  FolderRecord? backupRoot;
  for (final folder in allFolders) {
    if (folder.name == 'Backup' && folder.parentId == null) {
      backupRoot = folder;
      break;
    }
  }
  if (backupRoot == null) return null;
  final target =
      FolderTraversalService.sanitizeSegment(rule.albumName).toLowerCase();
  for (final folder in allFolders) {
    if (folder.parentId == backupRoot.id &&
        FolderTraversalService.sanitizeSegment(folder.name).toLowerCase() ==
            target) {
      return folder.id;
    }
  }
  return null;
}

/// Plans a full-source restore: every descendant file under [sourceFolderId].
BackupRestorePlan planBackupRestore({
  required String sourceFolderId,
  required List<FolderRecord> allFolders,
  required List<FileRecord> allFiles,
}) {
  final descendants = FolderTraversalService.resolveDescendants(
    targetFolderId: sourceFolderId,
    allFolders: allFolders,
    allFiles: allFiles,
  );
  final stats = FolderTraversalService.calculateStats(descendants);
  return BackupRestorePlan(
    items: descendants,
    totalFiles: stats.totalFiles,
    totalSizeMb: stats.totalSizeMb,
  );
}

/// Enqueues every planned file under `Backup/<source>/<tree>`.
///
/// [stripRootSegment] must be true only for a whole-source plan, whose
/// traversal subpaths begin with the source folder's own name; selections
/// already produce paths relative to the selected folder, so their first
/// segment is real and must be kept.
///
/// [policy] applies to existing targets: `skip` drops collisions while
/// `keepBoth`/`overwrite` pass through to the download queue.
Future<BackupRestoreSummary> enqueueBackupRestore({
  required BackupRestorePlan plan,
  required String sourceName,
  required DownloadConflictPolicy policy,
  required RestoreEnqueue enqueue,
  required RestoreConflictCheck checkConflict,
  bool stripRootSegment = true,
}) async {
  final root = 'Backup/$sourceName';
  var enqueued = 0;
  var skipped = 0;
  for (final item in plan.items) {
    // A whole-source traversal subpath starts with the source folder's own
    // name; drop it so files land under Backup/<source>/ rather than one level
    // too deep. Selection paths are already relative to the chosen folder.
    final tree =
        stripRootSegment ? _stripRootSegment(item.subpath) : item.subpath;
    final subpath = tree.isEmpty ? root : '$root/$tree';
    if (policy == DownloadConflictPolicy.skip &&
        await checkConflict(item.file.fileId, subpath: subpath)) {
      skipped++;
      continue;
    }
    await enqueue(item.file, subpath: subpath, policy: policy);
    enqueued++;
  }
  return BackupRestoreSummary(
    enqueued: enqueued,
    skipped: skipped,
    total: plan.items.length,
  );
}

/// Removes the first path segment from a tree-relative subpath.
String _stripRootSegment(String subpath) {
  final idx = subpath.indexOf('/');
  return idx == -1 ? '' : subpath.substring(idx + 1);
}

/// Returns the id of the backup source folder [folderId] sits under, or null
/// when [folderId] is not inside a root `Backup` tree.
///
/// The source is the direct child of the root `Backup` folder, not every
/// ancestor on the way up.
String? backupSourceFolderIdForFolder({
  required String folderId,
  required List<FolderRecord> allFolders,
}) {
  final byId = {for (final f in allFolders) f.id: f};
  var current = byId[folderId];
  var depth = 0;
  while (current != null && depth < 64) {
    depth++;
    final parentId = current.parentId;
    if (parentId == null) return null;
    final parent = byId[parentId];
    if (parent == null) return null;
    if (parent.name == 'Backup' && parent.parentId == null) {
      return current.id;
    }
    current = parent;
  }
  return null;
}

/// Returns the name of the backup source folder [folderId] sits under, or
/// null when [folderId] is not inside a root `Backup` tree.
///
/// Used by the browser to offer Restore only for backup folders, and to name
/// the restore destination after that source.
String? backupSourceNameForFolder({
  required String folderId,
  required List<FolderRecord> allFolders,
}) {
  final sourceId = backupSourceFolderIdForFolder(
    folderId: folderId,
    allFolders: allFolders,
  );
  if (sourceId == null) return null;
  for (final folder in allFolders) {
    if (folder.id == sourceId) return folder.name;
  }
  return null;
}

/// Plans a restore of an arbitrary set of selected files/folders.
///
/// [sourceRootId], when supplied, rebases each selected item relative to the
/// backup source folder so nested selections keep their full tree position
/// under `Backup/<source>`.
/// Plans a selection restore after syncing selected folder trees so nested
/// folder partitions are available locally before resolving descendants.
Future<BackupRestorePlan> planSelectionRestoreWithSync({
  required Set<String> folderIds,
  required Set<String> fileIds,
  required List<FolderRecord> Function() loadFolders,
  required List<FileRecord> Function() loadFiles,
  String? sourceRootId,
  Future<void> Function(String folderId)? syncFolderTree,
}) async {
  if (folderIds.isNotEmpty && syncFolderTree != null) {
    try {
      for (final folderId in folderIds) {
        await syncFolderTree(folderId);
      }
    } catch (e) {
      AppLogger.w('Could not sync selected restore folders: $e',
          tag: 'BackupRestore');
    }
  }
  return planSelectionRestore(
    folderIds: folderIds,
    fileIds: fileIds,
    allFolders: loadFolders(),
    allFiles: loadFiles(),
    sourceRootId: sourceRootId,
  );
}

BackupRestorePlan planSelectionRestore({
  required Set<String> folderIds,
  required Set<String> fileIds,
  required List<FolderRecord> allFolders,
  required List<FileRecord> allFiles,
  String? sourceRootId,
}) {
  final rawItems = FolderTraversalService.resolveMultiSelection(
    folderIds: folderIds,
    fileIds: fileIds,
    allFolders: allFolders,
    allFiles: allFiles,
  );
  final items = sourceRootId == null
      ? rawItems
      : _rebaseSelectionItems(rawItems, sourceRootId, allFolders);
  final stats = FolderTraversalService.calculateStats(items);
  return BackupRestorePlan(
    items: items,
    totalFiles: stats.totalFiles,
    totalSizeMb: stats.totalSizeMb,
  );
}

List<FolderFileItem> _rebaseSelectionItems(
  List<FolderFileItem> items,
  String sourceRootId,
  List<FolderRecord> allFolders,
) {
  final byId = {for (final folder in allFolders) folder.id: folder};
  return items.map((item) {
    final relativeFolder = _relativePathFromSource(
      item.file.folderId,
      sourceRootId,
      byId,
    );
    if (relativeFolder == null) return item;
    final fileName = FolderTraversalService.sanitizeSegment(item.file.name);
    return FolderFileItem(
      file: item.file,
      relativePath:
          relativeFolder.isEmpty ? fileName : '$relativeFolder/$fileName',
      subpath: relativeFolder,
    );
  }).toList();
}

String? _relativePathFromSource(
  String? folderId,
  String sourceRootId,
  Map<String, FolderRecord> byId,
) {
  if (folderId == null) return null;
  final segments = <String>[];
  var current = byId[folderId];
  var depth = 0;
  while (current != null && depth < 64) {
    depth++;
    if (current.id == sourceRootId) return segments.reversed.join('/');
    segments.add(FolderTraversalService.sanitizeSegment(current.name));
    current = current.parentId == null ? null : byId[current.parentId];
  }
  return null;
}

/// Coordinates a whole-source restore with the offline and missing-source guards.
///
/// Returns a failure (and enqueues nothing) when offline or when the source has
/// no backup folder on Telegram.
Future<Result<BackupRestoreSummary>> restoreBackupSource({
  required BackupRule rule,
  required List<FolderRecord> allFolders,
  required List<FileRecord> allFiles,
  required bool online,
  required DownloadConflictPolicy policy,
  required RestoreEnqueue enqueue,
  required RestoreConflictCheck checkConflict,
}) async {
  if (!online) {
    return const Failure(
      NetworkFailure('Cannot restore while offline. Connect and try again.'),
    );
  }
  final sourceFolderId = resolveBackupSourceFolder(
    rule: rule,
    allFolders: allFolders,
  );
  if (sourceFolderId == null) {
    return Failure(
      NotFoundFailure('No backup found for "${rule.albumName}" yet.'),
    );
  }
  final plan = planBackupRestore(
    sourceFolderId: sourceFolderId,
    allFolders: allFolders,
    allFiles: allFiles,
  );
  final summary = await enqueueBackupRestore(
    plan: plan,
    sourceName: FolderTraversalService.sanitizeSegment(rule.albumName),
    policy: policy,
    enqueue: enqueue,
    checkConflict: checkConflict,
  );
  return Success(summary);
}

/// Plans a full-source restore after optionally syncing the source folder
/// tree so nested partitions from another device are indexed locally first.
Future<BackupRestorePlan?> planRestoreSource({
  required BackupRule rule,
  required List<FolderRecord> Function() loadFolders,
  required List<FileRecord> Function() loadFiles,
  Future<void> Function(String sourceFolderId)? syncSourceTree,
}) async {
  var folders = loadFolders();
  final sourceFolderId = resolveBackupSourceFolder(
    rule: rule,
    allFolders: folders,
  );
  if (sourceFolderId == null) return null;
  if (syncSourceTree != null) {
    try {
      await syncSourceTree(sourceFolderId);
      folders = loadFolders();
      if (!folders.any((folder) => folder.id == sourceFolderId)) return null;
    } catch (e) {
      AppLogger.w('Could not sync backup source tree: $e',
          tag: 'BackupRestore');
    }
  }
  return planBackupRestore(
    sourceFolderId: sourceFolderId,
    allFolders: folders,
    allFiles: loadFiles(),
  );
}

/// Production adapter that syncs the source tree on demand before planning.
Future<BackupRestorePlan?> planRestoreSourceViaSync({
  required BackupRule rule,
  required bool online,
}) async {
  final HiveService hive;
  try {
    hive = HiveService.instance;
  } catch (e) {
    AppLogger.w('Restore planning unavailable: $e', tag: 'BackupRestore');
    return null;
  }
  return planRestoreSource(
    rule: rule,
    loadFolders: () => hive.allFolders,
    loadFiles: () => hive.allFiles,
    syncSourceTree: online
        ? (folderId) =>
            ServiceLocator.instance.syncService.ensureFolderTreeSynced(folderId)
        : null,
  );
}

/// Production adapter that restores a source through the app's download queue.
///
/// Kept in core so presentation code never reaches ServiceLocator directly.
Future<Result<BackupRestoreSummary>> restoreBackupSourceViaQueue({
  required BackupRule rule,
  required bool online,
  required DownloadConflictPolicy policy,
}) {
  final List<FolderRecord> folders;
  final List<FileRecord> files;
  try {
    final hive = HiveService.instance;
    folders = hive.allFolders;
    files = hive.allFiles;
  } catch (e, st) {
    AppLogger.w('Restore unavailable: $e',
        tag: 'BackupRestore', error: e, stackTrace: st);
    return Future.value(Failure(UnknownFailure('Restore unavailable: $e', e)));
  }
  final queue = ServiceLocator.instance.downloadQueue;
  return restoreBackupSource(
    rule: rule,
    allFolders: folders,
    allFiles: files,
    online: online,
    policy: policy,
    enqueue: (file,
            {String? subpath, policy = DownloadConflictPolicy.overwrite}) =>
        queue.enqueueDownload(file, subpath: subpath, policy: policy),
    checkConflict: (fileId, {subpath}) async {
      final file = files.firstWhere(
        (f) => f.fileId == fileId,
        orElse: () => FileRecord.empty(),
      );
      return file.fileId.isEmpty
          ? false
          : queue.checkFileConflict(file, subpath: subpath);
    },
  );
}
