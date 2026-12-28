/*
 * File: upload_file_picker_helper.dart
 * Description: Unified helper providing in-app device storage picking, directory uploads, and concurrency locking.
 */

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/navigation/navigation_intent.dart';
import '../../../../core/services/service_locator.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/battery_optimization_helper.dart';
import '../../../../core/utils/platform_support.dart';
import '../../../../core/utils/storage_permission_helper.dart';
import '../../../../shared/widgets/device_file_picker/device_file_picker_sheet.dart';
import '../../../../shared/widgets/device_file_picker/device_media_picker_sheet.dart';
import '../../../../shared/widgets/mobile_shell/mobile_add_action_sheet.dart';
import '../../../browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import '../../../../core/services/device_media_scanner.dart';
import 'upload_folder_helper.dart';
import 'upload_view_model.dart';

/// Static helper managing zero-copy in-app file picking, folder scanning, and concurrency mutex locking.
abstract final class UploadFilePickerHelper {
  static bool _isPicking = false;

  /// Whether a file or folder picking operation is currently active.
  static bool get isPicking => _isPicking;

  /// Opens the in-app device file picker sheet for direct, zero-copy uploads of any size.
  static Future<void> pickAndUploadFiles({
    required BuildContext context,
    required String? folderId,
    required UploadBloc uploadBloc,
  }) async {
    if (_isPicking) return;
    _isPicking = true;

    try {
      const uuid = Uuid();
      final List<UploadTask> tasks = [];

      if (PlatformSupport.isMobile) {
        final selectedFiles = await DeviceFilePickerSheet.show(context);
        if (!context.mounted ||
            selectedFiles == null ||
            selectedFiles.isEmpty) {
          return;
        }

        for (final file in selectedFiles) {
          if (!file.existsSync()) continue;
          final name = file.uri.pathSegments.lastWhere(
            (s) => s.isNotEmpty,
            orElse: () => 'file',
          );
          final size = file.lengthSync();

          tasks.add(
            UploadTask(
              id: uuid.v4(),
              path: file.path,
              name: name,
              size: size,
              folderId: folderId,
              isTemporaryCacheFile:
                  false, // Strict: Never delete permanent device files
            ),
          );
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          allowMultiple: true,
          withData: kIsWeb,
        );
        if (!context.mounted || result == null || result.files.isEmpty) {
          return;
        }
        for (final picked in result.files) {
          if (kIsWeb) {
            final data = picked.bytes;
            if (data == null) continue;
            tasks.add(
              UploadTask(
                id: uuid.v4(),
                bytes: data,
                name: picked.name,
                size: data.length,
                folderId: folderId,
              ),
            );
          } else {
            final pickedPath = picked.path;
            if (pickedPath == null || pickedPath.isEmpty) continue;
            final file = File(pickedPath);
            if (!file.existsSync()) continue;
            tasks.add(
              UploadTask(
                id: uuid.v4(),
                path: file.path,
                name: picked.name,
                size: await file.length(),
                folderId: folderId,
                isTemporaryCacheFile: false,
              ),
            );
          }
        }
      }

      if (tasks.isNotEmpty && context.mounted) {
        await BatteryOptimizationHelper.maybePromptBatteryOptimization(context);
        if (!context.mounted) return;
        uploadBloc.add(AddUploads(tasks));
        ServiceLocator.instance.navigation.navigateTo(
          AppDestination.transferUploads,
        );
      }
    } catch (e) {
      AppLogger.e(
        'Failed to pick files from device: $e',
        tag: 'UploadFilePicker',
      );
      if (context.mounted) {
        final colors = Theme.of(context).extension<AppColorsExtension>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error selecting files: $e'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: colors?.error,
          ),
        );
      }
    } finally {
      _isPicking = false;
    }
  }

  /// Builds upload tasks from picked media, reading bytes on web because
  /// `PlatformFile.path` throws in browsers.
  static List<UploadTask> buildMediaTasks(
    List<PlatformFile> files,
    String? folderId, {
    bool? web,
  }) {
    final isWeb = web ?? kIsWeb;
    final tasks = <UploadTask>[];
    const uuid = Uuid();
    for (final file in files) {
      if (isWeb) {
        final bytes = file.bytes;
        if (bytes == null) continue;
        tasks.add(
          UploadTask(
            id: uuid.v4(),
            bytes: bytes,
            name: file.name,
            size: bytes.length,
            folderId: folderId,
          ),
        );
      } else {
        final path = file.path;
        if (path == null || path.isEmpty) continue;
        tasks.add(
          UploadTask(
            id: uuid.v4(),
            path: path,
            bytes: file.bytes,
            name: file.name,
            size: file.size,
            folderId: folderId,
          ),
        );
      }
    }
    return tasks;
  }

  /// Opens the device media picker for zero-copy photo/video selection and upload.
  static Future<void> pickAndUploadMedia({
    required BuildContext context,
    required String? folderId,
    required UploadBloc uploadBloc,
  }) async {
    if (_isPicking) return;
    _isPicking = true;

    try {
      if (!PlatformSupport.supportsDeviceMediaLibrary) {
        // Web/Desktop fallback: use FilePicker with media filter
        final result = await FilePicker.platform.pickFiles(
          type: FileType.media,
          allowMultiple: true,
          withData: kIsWeb,
        );
        if (result == null || !context.mounted) return;
        final tasks = buildMediaTasks(result.files, folderId);
        if (tasks.isNotEmpty && context.mounted) {
          uploadBloc.add(AddUploads(tasks));
          ServiceLocator.instance.navigation.navigateTo(
            AppDestination.transferUploads,
          );
        }
        return;
      }

      // Mobile: open our custom media picker
      final selectedAssets = await DeviceMediaPickerSheet.show(context);
      if (selectedAssets == null ||
          selectedAssets.isEmpty ||
          !context.mounted) {
        return;
      }

      final List<UploadTask> tasks = [];
      const uuid = Uuid();

      for (final asset in selectedAssets) {
        final (path, isTemporary) = await DeviceMediaScanner.resolveUploadPath(
          asset,
        );
        final file = File(path);
        if (!file.existsSync()) continue;

        tasks.add(
          UploadTask(
            id: uuid.v4(),
            path: path,
            name: asset.title ?? 'media_${asset.id}',
            size: await file.length(),
            folderId: folderId,
            isTemporaryCacheFile: isTemporary,
          ),
        );
      }

      if (tasks.isNotEmpty && context.mounted) {
        await BatteryOptimizationHelper.maybePromptBatteryOptimization(context);
        if (!context.mounted) return;
        uploadBloc.add(AddUploads(tasks));
        ServiceLocator.instance.navigation.navigateTo(
          AppDestination.transferUploads,
        );
      }
    } catch (e) {
      AppLogger.e('Failed to pick media: $e', tag: 'UploadFilePicker');
      if (context.mounted) {
        final colors = Theme.of(context).extension<AppColorsExtension>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error selecting media: $e'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: colors?.error,
          ),
        );
      }
    } finally {
      _isPicking = false;
    }
  }

  /// Opens directory picker with concurrency protection and enqueues folder hierarchy for upload.
  static Future<void> pickAndUploadFolder({
    required BuildContext context,
    required String? targetParentFolderId,
    required UploadBloc uploadBloc,
  }) async {
    if (_isPicking) return;
    if (!PlatformSupport.supportsFolderUpload) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Folder upload is not available in the browser. Select files instead.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    _isPicking = true;

    try {
      final hasPermission =
          await StoragePermissionHelper.ensureStoragePermission(context);
      if (!hasPermission || !context.mounted) return;

      final dirPath = await FilePicker.platform.getDirectoryPath();
      if (dirPath == null || dirPath.isEmpty || !context.mounted) return;

      final scanResult = await UploadFolderHelper.scanAndQueueFolder(
        dirPath: dirPath,
        targetParentFolderId: targetParentFolderId,
        storageRepository: ServiceLocator.instance.storageRepository,
        uploadBloc: uploadBloc,
      );

      if (scanResult.filesCount > 0 && context.mounted) {
        await BatteryOptimizationHelper.maybePromptBatteryOptimization(context);
        if (!context.mounted) return;
        ServiceLocator.instance.navigation.navigateTo(
          AppDestination.transferUploads,
        );
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The selected folder contains no files to upload.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on FolderInaccessibleException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            behavior: SnackBarBehavior.floating,
            backgroundColor:
                Theme.of(context).extension<AppColorsExtension>()?.error,
          ),
        );
      }
    } catch (e) {
      AppLogger.e('Failed to pick folder: $e', tag: 'UploadFilePicker');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to read folder: $e'),
            behavior: SnackBarBehavior.floating,
            backgroundColor:
                Theme.of(context).extension<AppColorsExtension>()?.error,
          ),
        );
      }
    } finally {
      _isPicking = false;
    }
  }
}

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
