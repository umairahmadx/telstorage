/*
 * File: viewer_file_actions.dart
 * Description: Shared rename and delete prompts and mutation logic for image and video viewer file-detail actions.
 */

import 'package:flutter/material.dart';
import '../../../../core/errors/result.dart';
import '../../../../core/models/file_record.dart';
import '../../../../shared/widgets/dialogs/app_dialogs.dart';
import '../../../storage/domain/repositories/storage_repository_contract.dart';

/// Performs rename and delete mutations and prompts for files opened in viewers.
class ViewerFileActions {
  const ViewerFileActions._();

  /// Prompts for a new name and renames [file] through [repository].
  ///
  /// Returns the updated record, or `null` when cancelled or unsuccessful.
  static Future<FileRecord?> renameWithPrompt({
    required BuildContext context,
    required StorageRepositoryContract? repository,
    required FileRecord file,
  }) async {
    final requested =
        await AppDialogs.showRenameFile(context, fileName: file.name);
    if (!context.mounted || requested == null || requested.trim().isEmpty) {
      return null;
    }
    if (repository == null) {
      _showMessage(context, 'Unable to rename file. Storage is not ready.');
      return null;
    }
    final result = await renameFile(
      repository: repository,
      file: file,
      requestedName: requested,
    );
    if (!context.mounted) return null;
    final failure = result.failureOrNull;
    if (failure is CancelledFailure) return null;
    if (failure != null) {
      _showMessage(context, 'Failed to rename file: ${failure.message}');
      return null;
    }
    return result.dataOrNull;
  }

  /// Confirms and deletes [file] through [repository].
  ///
  /// Returns `true` only when the file was deleted successfully.
  static Future<bool> deleteWithPrompt({
    required BuildContext context,
    required StorageRepositoryContract? repository,
    required FileRecord file,
  }) async {
    final confirmed = await AppDialogs.showConfirm(
      context,
      title: 'Delete File',
      message:
          'Are you sure you want to delete "${file.name}"? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
    );
    if (!context.mounted || confirmed != true) return false;
    if (repository == null) {
      _showMessage(context, 'Unable to delete file. Storage is not ready.');
      return false;
    }
    final result = await deleteFile(
      repository: repository,
      file: file,
      confirmed: true,
    );
    if (!context.mounted) return false;
    final failure = result.failureOrNull;
    if (failure is CancelledFailure) return false;
    if (failure != null) {
      _showMessage(context, 'Failed to delete file: ${failure.message}');
      return false;
    }
    return true;
  }

  /// Renames [file] through [repository] and returns the updated record.
  ///
  /// A blank or missing [requestedName] is treated as a user cancellation.
  static Future<Result<FileRecord>> renameFile({
    required StorageRepositoryContract repository,
    required FileRecord file,
    required String? requestedName,
  }) async {
    final newName = requestedName?.trim();
    if (newName == null || newName.isEmpty) {
      return const Failure(CancelledFailure());
    }
    if (newName == file.name) return Success(file);
    try {
      final result = await repository.renameFile(file.fileId, newName);
      if (result.isFailure) {
        return Failure(result.failureOrNull!);
      }
      final updated = repository.getFile(file.fileId);
      if (updated != null && updated.name == newName) {
        return Success(updated);
      }
      return Success(_renamed(file, newName));
    } catch (error) {
      return Failure(UnknownFailure('Failed to rename file: $error', error));
    }
  }

  /// Deletes [file] through [repository] when the user confirmed the action.
  static Future<Result<void>> deleteFile({
    required StorageRepositoryContract repository,
    required FileRecord file,
    required bool confirmed,
  }) async {
    if (!confirmed) return const Failure(CancelledFailure());
    try {
      return await repository.deleteFile(file.fileId);
    } catch (error) {
      return Failure(UnknownFailure('Failed to delete file: $error', error));
    }
  }

  static void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Creates a display copy of [file] carrying [newName].
  ///
  /// Used when the repository accepted the rename but does not expose the
  /// updated record synchronously.
  static FileRecord _renamed(FileRecord file, String newName) {
    return FileRecord(
      fileId: file.fileId,
      name: newName,
      folderId: file.folderId,
      metadataMessageId: file.metadataMessageId,
      metadataFileId: file.metadataFileId,
      sizeMb: file.sizeMb,
      mimeType: file.mimeType,
      uploadedAt: file.uploadedAt,
      chunkCount: file.chunkCount,
      sha256Hash: file.sha256Hash,
      thumbnailFileId: file.thumbnailFileId,
    );
  }
}
