/*
 * File: backup_restore_service_test.dart
 * Description: Unit tests for the restore-from-backup orchestration —
 * source resolution, tree planning, restore-subpath layout, conflict policy,
 * and the offline guard.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/backup_restore_service.dart';

/// Records enqueued downloads without touching the real queue.
class _RecordingDownloadQueue {
  /// One entry per enqueued file: (fileId, subpath, policy).
  final List<({String fileId, String? subpath, DownloadConflictPolicy policy})>
      calls = [];

  /// File ids considered already present on disk (conflict simulation).
  final Set<String> existingOnDisk = {};

  /// Conflict probes recorded with the target restore subpath.
  final List<({String fileId, String? subpath})> conflictChecks = [];

  /// Reports whether [file] would collide at [subpath].
  Future<bool> checkConflict(String fileId, {String? subpath}) async {
    conflictChecks.add((fileId: fileId, subpath: subpath));
    return existingOnDisk.contains(fileId);
  }

  /// Records one enqueue.
  Future<void> enqueue(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    calls.add((fileId: file.fileId, subpath: subpath, policy: policy));
  }
}

FolderRecord folder(String id, String name, {String? parentId}) => FolderRecord(
      id: id,
      name: name,
      parentId: parentId,
      createdAt: DateTime(2026, 1, 1),
    );

FileRecord file(String id, String name, String folderId, {double mb = 1}) =>
    FileRecord(
      fileId: id,
      name: name,
      folderId: folderId,
      metadataMessageId: 1,
      sizeMb: mb,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'h',
    );

BackupRule cameraRule({String? albumFolderId}) => BackupRule(
      id: 'camera',
      albumName: 'Camera',
      enabled: true,
      albumFolderId: albumFolderId,
    );

void main() {
  group('resolveSourceFolder (album source)', () {
    test('uses the cached album folder id when present', () {
      final folders = [
        folder('backup-root', 'Backup'),
        folder('camera-folder', 'Camera', parentId: 'backup-root'),
      ];

      final resolved = resolveBackupSourceFolder(
        rule: cameraRule(albumFolderId: 'camera-folder'),
        allFolders: folders,
      );

      expect(resolved, 'camera-folder');
    });

    test('resolves by sanitized name under the Backup root when uncached', () {
      final folders = [
        folder('backup-root', 'Backup'),
        folder('screens-folder', 'Screenshots', parentId: 'backup-root'),
        folder('unrelated', 'Screenshots'),
      ];
      final rule = BackupRule(
        id: 'album:Screenshots',
        albumName: 'Screenshots',
      );

      final resolved = resolveBackupSourceFolder(
        rule: rule,
        allFolders: folders,
      );

      expect(resolved, 'screens-folder',
          reason: 'Must match the Backup child, not an unrelated folder');
    });

    test('returns null when the source has no backup folder', () {
      final folders = [folder('backup-root', 'Backup')];

      final resolved = resolveBackupSourceFolder(
        rule: cameraRule(),
        allFolders: folders,
      );

      expect(resolved, isNull);
    });
  });

  group('planRestore', () {
    test('collects the full descendant tree and its size', () {
      final folders = [
        folder('src', 'Camera'),
        folder('sub', 'Trip', parentId: 'src'),
      ];
      final files = [
        file('f1', 'a.jpg', 'src', mb: 2),
        file('f2', 'b.jpg', 'sub', mb: 3),
      ];

      final plan = planBackupRestore(
        sourceFolderId: 'src',
        allFolders: folders,
        allFiles: files,
      );

      expect(plan.items.length, 2);
      expect(plan.totalFiles, 2);
      expect(plan.totalSizeMb, closeTo(5.0, 0.001));
    });

    test('an empty source folder plans zero files', () {
      final plan = planBackupRestore(
        sourceFolderId: 'empty',
        allFolders: [folder('empty', 'Camera')],
        allFiles: const [],
      );

      expect(plan.totalFiles, 0);
    });
  });

  group('enqueueRestore', () {
    late _RecordingDownloadQueue queue;

    setUp(() => queue = _RecordingDownloadQueue());

    test('prefixes the restore subpath with Backup/<source>/<tree>', () async {
      final folders = [
        folder('src', 'Camera'),
        folder('sub', 'Trip', parentId: 'src'),
      ];
      final files = [
        file('f1', 'a.jpg', 'src'),
        file('f2', 'b.jpg', 'sub'),
      ];
      final plan = planBackupRestore(
        sourceFolderId: 'src',
        allFolders: folders,
        allFiles: files,
      );

      final summary = await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.keepBoth,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(summary.enqueued, 2);
      final byId = {for (final c in queue.calls) c.fileId: c};
      expect(byId['f1']!.subpath, 'Backup/Camera',
          reason: 'Root files land directly under the source folder');
      expect(byId['f2']!.subpath, 'Backup/Camera/Trip',
          reason: 'Nested files mirror their subfolder tree');
      expect(byId['f1']!.policy, DownloadConflictPolicy.keepBoth);
    });

    test('skip policy skips files already on disk', () async {
      final files = [file('f1', 'a.jpg', 'src'), file('f2', 'b.jpg', 'src')];
      final plan = planBackupRestore(
        sourceFolderId: 'src',
        allFolders: [folder('src', 'Camera')],
        allFiles: files,
      );
      queue.existingOnDisk.add('f1');

      final summary = await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.skip,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(summary.enqueued, 1);
      expect(summary.skipped, 1);
      expect(queue.calls.single.fileId, 'f2');
    });

    test('skip policy probes conflicts at the restored nested subpath',
        () async {
      final folders = [
        folder('src', 'Camera'),
        folder('sub', 'Trip', parentId: 'src'),
      ];
      final files = [
        file('f1', 'a.jpg', 'src'),
        file('f2', 'b.jpg', 'sub'),
      ];
      final plan = planBackupRestore(
        sourceFolderId: 'src',
        allFolders: folders,
        allFiles: files,
      );

      await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.skip,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(queue.conflictChecks.length, 2);
      expect(
        queue.conflictChecks.map((c) => c.subpath),
        containsAll(['Backup/Camera', 'Backup/Camera/Trip']),
        reason: 'Conflict checks must target the restore destination, not '
            'the default extension subfolder',
      );
    });

    test('keepBoth enqueues every file regardless of conflicts', () async {
      final files = [file('f1', 'a.jpg', 'src')];
      final plan = planBackupRestore(
        sourceFolderId: 'src',
        allFolders: [folder('src', 'Camera')],
        allFiles: files,
      );
      queue.existingOnDisk.add('f1');

      final summary = await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.keepBoth,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(summary.enqueued, 1);
      expect(summary.skipped, 0);
    });

    test('nested selection restore keeps ancestry under the backup source',
        () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('year', '2024', parentId: 'cam'),
        folder('trip', 'Trip', parentId: 'year'),
      ];
      final files = [
        file('f1', 'a.jpg', 'trip'),
        file('f2', 'b.jpg', 'year'),
      ];
      final plan = planSelectionRestore(
        folderIds: const {'trip'},
        fileIds: const {'f2'},
        allFolders: folders,
        allFiles: files,
        sourceRootId: 'cam',
      );

      await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.keepBoth,
        stripRootSegment: false,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      final byId = {for (final c in queue.calls) c.fileId: c};
      expect(byId['f1']!.subpath, 'Backup/Camera/2024/Trip',
          reason: 'Nested folder ancestry must be preserved');
      expect(byId['f2']!.subpath, 'Backup/Camera/2024',
          reason: 'A file selected inside a nested folder keeps its path');
    });

    test('a selection restore keeps its own first folder segment', () async {
      // Selections resolve relative to the chosen folder, so a nested folder's
      // name must not be stripped (stripRootSegment: false).
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('trip', 'Trip', parentId: 'cam'),
      ];
      final files = [file('f1', 'a.jpg', 'trip')];
      final plan = planSelectionRestore(
        folderIds: const {'trip'},
        fileIds: const {},
        allFolders: folders,
        allFiles: files,
      );

      await enqueueBackupRestore(
        plan: plan,
        sourceName: 'Camera',
        policy: DownloadConflictPolicy.keepBoth,
        stripRootSegment: false,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(queue.calls.single.subpath, 'Backup/Camera/Trip',
          reason: 'The selected folder name is a real path segment');
    });
  });

  group('browser selection support', () {
    test('names the source folder for any folder inside a Backup tree', () {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('trip', 'Trip', parentId: 'cam'),
      ];

      expect(
        backupSourceNameForFolder(folderId: 'cam', allFolders: folders),
        'Camera',
      );
      expect(
        backupSourceNameForFolder(folderId: 'trip', allFolders: folders),
        'Camera',
        reason: 'Documents nested deeper still restore under their source',
      );
      expect(
        backupSourceNameForFolder(folderId: 'root', allFolders: folders),
        isNull,
      );
    });

    test('returns null for a folder outside any Backup tree', () {
      final folders = [
        folder('work', 'Work'),
        folder('sub', 'Sub', parentId: 'work'),
      ];

      expect(
        backupSourceNameForFolder(folderId: 'sub', allFolders: folders),
        isNull,
      );
    });

    test('resolves the backup source folder id for nested folders', () {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('year', '2024', parentId: 'cam'),
        folder('trip', 'Trip', parentId: 'year'),
      ];

      expect(
        backupSourceFolderIdForFolder(folderId: 'trip', allFolders: folders),
        'cam',
      );
      expect(
        backupSourceFolderIdForFolder(folderId: 'root', allFolders: folders),
        isNull,
      );
    });

    test('plans a selection restore with the selected files only', () {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
      ];
      final files = [
        file('f1', 'a.jpg', 'cam', mb: 2),
        file('f2', 'b.jpg', 'cam', mb: 3),
      ];

      final plan = planSelectionRestore(
        folderIds: const {},
        fileIds: const {'f1'},
        allFolders: folders,
        allFiles: files,
      );

      expect(plan.totalFiles, 1);
      expect(plan.totalSizeMb, closeTo(2.0, 0.001));
    });
  });

  group('planRestoreSource sync', () {
    test('syncs the source tree and plans freshly indexed nested files',
        () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('year', '2024', parentId: 'cam'),
      ];
      final files = <FileRecord>[];
      final synced = <String>[];

      final plan = await planRestoreSource(
        rule: cameraRule(albumFolderId: 'cam'),
        loadFolders: () => folders,
        loadFiles: () => files,
        syncSourceTree: (folderId) async {
          synced.add(folderId);
          files.add(file('nested', 'trip.jpg', 'year', mb: 4));
        },
      );

      expect(synced, equals(['cam']));
      expect(plan, isNotNull);
      expect(plan!.totalFiles, equals(1));
      expect(plan.totalSizeMb, closeTo(4.0, 0.001));
    });

    test('does not sync when no source folder resolves', () async {
      var syncCalled = false;
      final plan = await planRestoreSource(
        rule: cameraRule(),
        loadFolders: () => [folder('root', 'Backup')],
        loadFiles: () => const [],
        syncSourceTree: (_) async => syncCalled = true,
      );

      expect(plan, isNull);
      expect(syncCalled, isFalse);
    });

    test('falls back to locally indexed files when tree sync fails', () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root')
      ];
      final files = [file('local', 'local.jpg', 'cam')];

      final plan = await planRestoreSource(
        rule: cameraRule(albumFolderId: 'cam'),
        loadFolders: () => folders,
        loadFiles: () => files,
        syncSourceTree: (_) async => throw Exception('offline'),
      );

      expect(plan, isNotNull);
      expect(plan!.totalFiles, equals(1));
    });
  });

  group('planSelectionRestoreWithSync', () {
    test('syncs selected folders before resolving nested files', () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('year', '2024', parentId: 'cam'),
        folder('trip', 'Trip', parentId: 'year'),
      ];
      final files = <FileRecord>[];
      final synced = <String>[];

      final plan = await planSelectionRestoreWithSync(
        folderIds: const {'year'},
        fileIds: const {},
        sourceRootId: 'cam',
        loadFolders: () => folders,
        loadFiles: () => files,
        syncFolderTree: (folderId) async {
          synced.add(folderId);
          files.add(file('f1', 'a.jpg', 'year'));
          files.add(file('f2', 'b.jpg', 'trip'));
        },
      );

      expect(synced, equals(['year']));
      expect(plan.totalFiles, equals(2));
      final byId = {for (final item in plan.items) item.file.fileId: item};
      expect(byId['f1']!.subpath, equals('2024'));
      expect(byId['f2']!.subpath, equals('2024/Trip'));
    });

    test('falls back to local files when selected folder sync fails', () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('year', '2024', parentId: 'cam'),
      ];
      final files = [file('local', 'local.jpg', 'year')];

      final plan = await planSelectionRestoreWithSync(
        folderIds: const {'year'},
        fileIds: const {},
        sourceRootId: 'cam',
        loadFolders: () => folders,
        loadFiles: () => files,
        syncFolderTree: (_) async => throw Exception('offline'),
      );

      expect(plan.totalFiles, equals(1));
      expect(plan.items.single.file.fileId, equals('local'));
    });

    test('continues syncing remaining selected folders after one fails',
        () async {
      final folders = [
        folder('root', 'Backup'),
        folder('cam', 'Camera', parentId: 'root'),
        folder('bad', 'Bad', parentId: 'cam'),
        folder('good', 'Good', parentId: 'cam'),
      ];
      final files = [file('local', 'local.jpg', 'bad')];
      final synced = <String>[];

      final plan = await planSelectionRestoreWithSync(
        folderIds: const {'bad', 'good'},
        fileIds: const {},
        sourceRootId: 'cam',
        loadFolders: () => folders,
        loadFiles: () => files,
        syncFolderTree: (folderId) async {
          synced.add(folderId);
          if (folderId == 'bad') throw Exception('offline');
          files.add(file('remote', 'remote.jpg', 'good'));
        },
      );

      expect(synced, equals(['bad', 'good']));
      expect(plan.totalFiles, equals(2));
      expect(
        plan.items.map((item) => item.file.fileId).toSet(),
        equals({'local', 'remote'}),
      );
    });
  });

  group('offline guard', () {
    test('returns a failure and enqueues nothing when offline', () async {
      final queue = _RecordingDownloadQueue();
      final result = await restoreBackupSource(
        rule: cameraRule(albumFolderId: 'src'),
        allFolders: [folder('src', 'Camera')],
        allFiles: [file('f1', 'a.jpg', 'src')],
        online: false,
        policy: DownloadConflictPolicy.keepBoth,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull!.message.toLowerCase(), contains('offline'));
      expect(queue.calls, isEmpty);
    });

    test('returns a failure when the source has no backup folder', () async {
      final queue = _RecordingDownloadQueue();
      final result = await restoreBackupSource(
        rule: cameraRule(),
        allFolders: [folder('backup-root', 'Backup')],
        allFiles: const [],
        online: true,
        policy: DownloadConflictPolicy.keepBoth,
        enqueue: queue.enqueue,
        checkConflict: queue.checkConflict,
      );

      expect(result.isFailure, isTrue);
      expect(
          result.failureOrNull!.message.toLowerCase(), contains('no backup'));
    });
  });
}
