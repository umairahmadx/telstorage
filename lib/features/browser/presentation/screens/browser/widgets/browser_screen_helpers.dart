/*
 * File: browser_screen_helpers.dart
 * Description: Category filter chip bar, file opener dispatch, and batch bar helpers extracted from BrowserScreen.
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/backup_restore_service.dart';
import 'package:telstorage/core/services/document_viewer_cache_service.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/audio_player/audio_player_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/document_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/image_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/video_player_screen.dart';
import 'package:telstorage/shared/widgets/bars/app_batch_action_bar.dart';
import '../viewmodel/browser_view_model.dart';
import 'browser_batch_actions.dart';

/// Stateless helper methods extracted from BrowserScreen to keep it under the 500-line limit.
abstract final class BrowserScreenHelpers {
  /// Opens [file] in its matching viewer or calls [onFallback] when no inline viewer exists.
  static void openFile(
    BuildContext context, {
    required FileRecord file,
    required List<FileRecord> allFiles,
    required ValueChanged<FileRecord> onFallback,
  }) {
    if (ImageViewerCacheService.isImageRecord(file)) {
      final images =
          allFiles.where(ImageViewerCacheService.isImageRecord).toList();
      final idx = images.indexWhere((img) => img.fileId == file.fileId);
      ImageViewerScreen.open(
        context,
        images: images,
        initialIndex: idx >= 0 ? idx : 0,
        heroPrefix: 'browser',
      );
    } else if (VideoPlayerScreen.isVideoRecord(file)) {
      final videos = allFiles.where(VideoPlayerScreen.isVideoRecord).toList();
      final idx = videos.indexWhere((vid) => vid.fileId == file.fileId);
      VideoPlayerScreen.open(
        context,
        videos: videos,
        initialIndex: idx >= 0 ? idx : 0,
        heroPrefix: 'browser',
      );
    } else if (AudioPlayerScreen.isAudioRecord(file)) {
      final tracks = allFiles.where(AudioPlayerScreen.isAudioRecord).toList();
      final idx = tracks.indexWhere((t) => t.fileId == file.fileId);
      AudioPlayerScreen.open(
        context,
        tracks: tracks,
        initialIndex: idx >= 0 ? idx : 0,
        heroPrefix: 'browser',
      );
    } else if (DocumentViewerCacheService.isDocumentRecord(file)) {
      DocumentViewerScreen.open(context, file: file);
    } else {
      onFallback(file);
    }
  }

  /// Whether the current folder sits inside a root `Backup` tree.
  static bool canRestoreFromCurrentFolder(BrowserState state) {
    final folderId = state.currentFolderId;
    if (folderId == null) return false;
    try {
      final allFolders =
          ServiceLocator.instance.storageRepository.currentFolders;
      return backupSourceNameForFolder(
            folderId: folderId,
            allFolders: allFolders,
          ) !=
          null;
    } catch (_) {
      return backupSourceNameForFolder(
            folderId: folderId,
            allFolders: state.folders,
          ) !=
          null;
    }
  }

  /// Builds the batch multi-selection action bar for [state].
  static Widget buildBatchBar(BuildContext context, BrowserState state) {
    final visibleFolderIds = state.folders.map((f) => f.id).toSet();
    final visibleFileIds = state.files.map((f) => f.fileId).toSet();
    final totalVisible = visibleFolderIds.length + visibleFileIds.length;
    final isAllSelected = totalVisible > 0 &&
        visibleFolderIds.every(state.selectedFolderIds.contains) &&
        visibleFileIds.every(state.selectedFileIds.contains);
    final selectedCount =
        state.selectedFolderIds.length + state.selectedFileIds.length;

    return AppBatchActionBar(
      selectedCount: selectedCount,
      isAllSelected: isAllSelected,
      onClearSelection: () => context.read<BrowserBloc>().add(ClearSelection()),
      onToggleSelectAll: () => context
          .read<BrowserBloc>()
          .add(ToggleSelectAll(selectAll: !isAllSelected)),
      onDownload: () => BrowserBatchActions.handleBatchDownload(context, state),
      onRestore: canRestoreFromCurrentFolder(state)
          ? () => BrowserBatchActions.handleBatchRestore(context, state)
          : null,
      onDelete: () => BrowserBatchActions.handleBatchDelete(context, state),
      onMove: () => context.read<BrowserBloc>().add(SetClipboard(
            mode: ClipboardMode.move,
            fileIds: state.selectedFileIds,
            folderIds: state.selectedFolderIds,
            sourceFolderId: state.currentFolderId,
          )),
      onCopy: () => context.read<BrowserBloc>().add(SetClipboard(
            mode: ClipboardMode.copy,
            fileIds: state.selectedFileIds,
            folderIds: state.selectedFolderIds,
            sourceFolderId: state.currentFolderId,
          )),
    );
  }
}

/// Horizontal category filter chip bar shown at root browser directory.
class BrowserCategoryFilterBar extends StatelessWidget {
  /// Current browser state holding active category.
  final BrowserState state;

  /// Whether desktop horizontal padding should be applied.
  final bool isDesktopChrome;

  /// Constructs BrowserCategoryFilterBar.
  const BrowserCategoryFilterBar({
    super.key,
    required this.state,
    required this.isDesktopChrome,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    const categories = [
      ('All', null),
      ('Images', AppConstants.categoryImages),
      ('Videos', AppConstants.categoryVideos),
      ('Docs', AppConstants.categoryDocuments),
      ('Audio', AppConstants.categoryAudio),
      ('Archives', AppConstants.categoryArchives),
    ];

    return SizedBox(
      height: isDesktopChrome ? 52 : 44,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(
          horizontal: isDesktopChrome ? 24 : 16,
          vertical: isDesktopChrome ? 8 : 4,
        ),
        scrollDirection: Axis.horizontal,
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (ctx, i) {
          final (label, cat) = categories[i];
          final isSelected = state.category == cat;
          return FilterChip(
            label: Text(label),
            selected: isSelected,
            onSelected: (_) {
              HapticFeedback.selectionClick();
              context.read<BrowserBloc>().add(
                    LoadDirectory(
                      folderId: state.currentFolderId,
                      category: cat,
                    ),
                  );
            },
            backgroundColor: colors.bgSurface,
            selectedColor: colors.accentPrimary.withValues(alpha: 0.15),
            labelStyle: TextStyle(
              color: isSelected ? colors.textPrimary : colors.textSecondary,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              fontSize: 12,
            ),
            side: BorderSide(
              color: isSelected ? colors.accentPrimary : colors.borderSubtle,
            ),
          );
        },
      ),
    );
  }
}
