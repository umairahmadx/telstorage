/*
 * File: mobile_shell_actions.dart
 * Description: Upload, media picker, folder picker, and create-folder dialog helpers extracted from MobileShell.
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_file_picker_helper.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';
import 'mobile_add_action_sheet.dart';

/// Encapsulates upload and folder-creation actions triggered by the shell chrome.
abstract final class MobileShellActions {
  /// Displays the adaptive add/upload modal.
  static void showAddMenu(BuildContext context, {required int currentIndex}) {
    HapticFeedback.mediumImpact();
    MobileAddActionSheet.show(
      context,
      onMedia: () => pickAndUploadMedia(context, currentIndex: currentIndex),
      onFiles: () => pickAndUploadFiles(context, currentIndex: currentIndex),
      onFolder: PlatformSupport.supportsFolderUpload
          ? () => pickAndUploadFolder(context, currentIndex: currentIndex)
          : null,
      onNewFolder:
          currentIndex == 1 ? () => showCreateFolderDialog(context) : null,
    );
  }

  /// Opens device media picker and enqueues selected photos/videos for upload.
  static Future<void> pickAndUploadMedia(
    BuildContext context, {
    required int currentIndex,
  }) async {
    final browserState = context.read<BrowserBloc>().state;
    final currentFolderId =
        currentIndex == 1 ? browserState.currentFolderId : null;

    await UploadFilePickerHelper.pickAndUploadMedia(
      context: context,
      folderId: currentFolderId,
      uploadBloc: context.read<UploadBloc>(),
    );
  }

  /// Opens directory picker and enqueues folder files with hierarchy for upload.
  static Future<void> pickAndUploadFolder(
    BuildContext context, {
    required int currentIndex,
  }) async {
    final browserState = context.read<BrowserBloc>().state;
    final currentFolderId =
        currentIndex == 1 ? browserState.currentFolderId : null;

    await UploadFilePickerHelper.pickAndUploadFolder(
      context: context,
      targetParentFolderId: currentFolderId,
      uploadBloc: context.read<UploadBloc>(),
    );
  }

  /// Opens file picker and enqueues selected files for upload.
  static Future<void> pickAndUploadFiles(
    BuildContext context, {
    required int currentIndex,
  }) async {
    final browserState = context.read<BrowserBloc>().state;
    final currentFolderId =
        currentIndex == 1 ? browserState.currentFolderId : null;

    await UploadFilePickerHelper.pickAndUploadFiles(
      context: context,
      folderId: currentFolderId,
      uploadBloc: context.read<UploadBloc>(),
    );
  }

  /// Shows dialog for creating a new folder in browser view.
  static Future<void> showCreateFolderDialog(BuildContext context) async {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final ctrl = TextEditingController();
    final folderName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.bgSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'New Folder',
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: colors.textPrimary),
          decoration: InputDecoration(
            hintText: 'Folder name',
            hintStyle: TextStyle(color: colors.textTertiary),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.borderSubtle),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.accentPrimary),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: TextStyle(color: colors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.accentPrimary,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text('Create', style: TextStyle(color: colors.bgPrimary)),
          ),
        ],
      ),
    );

    if (folderName != null && folderName.isNotEmpty && context.mounted) {
      context.read<BrowserBloc>().add(CreateFolder(folderName));
    }
  }
}
