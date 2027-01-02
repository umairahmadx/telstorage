/*
 * File: browser_batch_actions.dart
 * Description: Controller handling batch action confirmations and executions for multi-selected browser items.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/backup_restore_service.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/widgets/browser_dialogs.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/widgets/backup_restore_dialog.dart';
import 'package:telstorage/shared/widgets/dialogs/app_dialogs.dart';

/// Controller coordinating confirmation dialogs and execution for browser batch actions.
abstract final class BrowserBatchActions {
  /// Displays a destructive confirmation dialog before executing a batch delete.
  static Future<void> handleBatchDelete(
    BuildContext context,
    BrowserState state,
  ) async {
    final folderCount = state.selectedFolderIds.length;
    final fileCount = state.selectedFileIds.length;
    final total = folderCount + fileCount;
    if (total == 0) return;

    final String title;
    final String message;

    if (folderCount > 0 && fileCount == 0) {
      final folderLabel = folderCount == 1 ? 'folder' : 'folders';
      title = 'Delete $folderCount $folderLabel?';
      message =
          'All contents inside the selected $folderLabel will be permanently deleted. This action cannot be undone.';
    } else if (fileCount > 0 && folderCount == 0) {
      final fileLabel = fileCount == 1 ? 'file' : 'files';
      title = 'Delete $fileCount $fileLabel?';
      message =
          'The selected $fileLabel will be permanently deleted. This action cannot be undone.';
    } else {
      final folderLabel = folderCount == 1 ? 'folder' : 'folders';
      final fileLabel = fileCount == 1 ? 'file' : 'files';
      title = 'Delete $total items?';
      message =
          'The selected $folderCount $folderLabel and $fileCount $fileLabel (and their contents) will be permanently deleted. This action cannot be undone.';
    }

    final confirmed = await AppDialogs.showConfirm(
      context,
      title: title,
      message: message,
      confirmText: 'Delete',
      isDestructive: true,
    );

    if (confirmed == true && context.mounted) {
      context.read<BrowserBloc>().add(BatchDelete());
    }
  }

  /// Ensures selected folder trees are indexed before counting or restoring.
  static Future<void> _syncSelectedFolders(Set<String> folderIds) async {
    if (folderIds.isEmpty) return;
    try {
      for (final folderId in folderIds) {
        await ServiceLocator.instance.syncService
            .ensureFolderTreeSynced(folderId);
      }
    } catch (e) {
      AppLogger.w('Could not sync selected folder trees: $e',
          tag: 'BrowserBatchActions');
    }
  }

  /// Displays download confirmation dialog and initiates batch download of selected items.
  static Future<void> handleBatchDownload(
    BuildContext context,
    BrowserState state,
  ) async {
    if (state.selectedFolderIds.isEmpty && state.selectedFileIds.isEmpty) {
      return;
    }

    if (!await Connectivity.hasConnection()) {
      if (!context.mounted) return;
      await AppDialogs.showInfo(
        context,
        title: 'Offline',
        message:
            'You are currently offline. Please check your internet connection to download files.',
      );
      return;
    }

    await _syncSelectedFolders(state.selectedFolderIds);
    final repo = ServiceLocator.instance.storageRepository;
    final items = FolderTraversalService.resolveMultiSelection(
      folderIds: state.selectedFolderIds,
      fileIds: state.selectedFileIds,
      allFolders: repo.currentFolders,
      allFiles: repo.currentFiles,
    );
    final stats = FolderTraversalService.calculateStats(items);

    if (stats.totalFiles == 0) {
      if (!context.mounted) return;
      await AppDialogs.showInfo(
        context,
        title: 'No Files Selected',
        message: 'The selected item(s) contain no files to download.',
      );
      return;
    }

    if (!context.mounted) return;
    final ok = await BrowserDialogs.showBatchDownloadConfirmation(
      context,
      fileCount: stats.totalFiles,
      totalSizeMb: stats.totalSizeMb,
    );

    if (ok == true && context.mounted) {
      context.read<BrowserBloc>().add(BatchDownload(
            conflictResolver: (fileName) => AppDialogs.showFileConflictDialog(
                context,
                fileName: fileName,
                isBatch: true),
          ));
    }
  }

  /// Restores the selected items of a backup source to the device.
  ///
  /// Only offered when the current folder sits inside a root `Backup` tree;
  /// reuses the same restore service and confirm sheet as the source card.
  static Future<void> handleBatchRestore(
    BuildContext context,
    BrowserState state,
  ) async {
    if (state.selectedFolderIds.isEmpty && state.selectedFileIds.isEmpty) {
      return;
    }
    final currentFolderId = state.currentFolderId;
    if (currentFolderId == null) return;

    final repo = ServiceLocator.instance.storageRepository;
    final allFolders = repo.currentFolders;

    final sourceFolderId = backupSourceFolderIdForFolder(
      folderId: currentFolderId,
      allFolders: allFolders,
    );
    final sourceName = backupSourceNameForFolder(
      folderId: currentFolderId,
      allFolders: allFolders,
    );
    if (sourceFolderId == null || sourceName == null) return;

    final plan = await planSelectionRestoreWithSync(
      folderIds: state.selectedFolderIds,
      fileIds: state.selectedFileIds,
      sourceRootId: sourceFolderId,
      loadFolders: () => repo.currentFolders,
      loadFiles: () => repo.currentFiles,
      syncFolderTree: (folderId) =>
          ServiceLocator.instance.syncService.ensureFolderTreeSynced(folderId),
    );
    final allFiles = repo.currentFiles;
    if (plan.totalFiles == 0) {
      if (!context.mounted) return;
      await AppDialogs.showInfo(
        context,
        title: 'Nothing to Restore',
        message: 'The selected item(s) contain no files to restore.',
      );
      return;
    }
    if (!context.mounted) return;

    final decision = await showBackupRestoreDialog(
      context,
      sourceName: sourceName,
      fileCount: plan.totalFiles,
      totalSizeMb: plan.totalSizeMb,
    );
    if (decision == null || !context.mounted) return;

    if (!await Connectivity.hasConnection()) {
      if (!context.mounted) return;
      await AppDialogs.showInfo(
        context,
        title: 'Offline',
        message: 'You are currently offline. Connect to restore files.',
      );
      return;
    }

    final queue = ServiceLocator.instance.downloadQueue;
    final summary = await enqueueBackupRestore(
      plan: plan,
      sourceName: sourceName,
      policy: decision.policy,
      // Selection subpaths are relative to the chosen folder, not the source.
      stripRootSegment: false,
      enqueue: (file,
              {String? subpath, policy = DownloadConflictPolicy.overwrite}) =>
          queue.enqueueDownload(file, subpath: subpath, policy: policy),
      checkConflict: (fileId, {subpath}) async {
        final file = allFiles.firstWhere(
          (f) => f.fileId == fileId,
          orElse: () => FileRecord.empty(),
        );
        return file.fileId.isEmpty
            ? false
            : queue.checkFileConflict(file, subpath: subpath);
      },
    );
    if (!context.mounted) return;
    context.read<BrowserBloc>().add(ClearSelection());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Restoring ${summary.enqueued} file(s)… Follow progress in Downloads.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
