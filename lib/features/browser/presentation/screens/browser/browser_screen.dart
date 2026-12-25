/*
 * File: browser_screen.dart
 * Description: File and folder browser view providing directory navigation, search, and file actions using centralized shared widgets.
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/services/document_viewer_cache_service.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/backup_restore_service.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/audio_player/audio_player_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/document_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/image_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/video_player_screen.dart';
import 'package:telstorage/shared/widgets/app_search_field.dart';
import 'package:telstorage/shared/widgets/bars/app_batch_action_bar.dart';
import 'package:telstorage/shared/widgets/feedback/app_empty_state.dart';
import 'package:telstorage/shared/widgets/mobile_shell.dart';
import 'package:telstorage/shared/widgets/tiles/app_file_tile.dart';
import 'package:telstorage/shared/widgets/tiles/app_folder_tile.dart';
import 'package:telstorage/shared/widgets/typography/app_section_label.dart';
import 'viewmodel/browser_view_model.dart';
import 'widgets/browser_batch_actions.dart';
import 'widgets/browser_dialogs.dart';
import 'widgets/browser_floating_clipboard_bar.dart';
import 'widgets/browser_grid_content.dart';

/// Screen component rendering file directory navigation and management.
class BrowserScreen extends StatefulWidget {
  /// Initial folder ID to open.
  final String? currentFolderId;

  /// Optional media category filter.
  final String? category;

  /// Constructs BrowserScreen.
  const BrowserScreen({super.key, this.currentFolderId, this.category});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

/// State controller for BrowserScreen handling search and UI updates.
class _BrowserScreenState extends State<BrowserScreen> {
  /// Search input text controller.
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    context.read<BrowserBloc>().add(LoadDirectory(
        folderId: widget.currentFolderId, category: widget.category));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return BlocConsumer<BrowserBloc, BrowserState>(
      listener: (context, state) {
        if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
          _searchCtrl.clear();
        }
        if (state.errorMessage != null &&
            state.errorMessage != 'No internet connection') {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.errorMessage!),
              backgroundColor: colors.error,
            ),
          );
        }
      },
      builder: (context, state) {
        final canGoUp = state.currentFolderId != null ||
            (state.category != null && widget.category == null);

        String? currentFolderName;
        if (state.currentFolderId != null) {
          try {
            if (ServiceLocator.instance.isInitialized) {
              currentFolderName = ServiceLocator.instance.storageRepository
                  .getFolder(state.currentFolderId!)
                  ?.name;
            }
          } catch (_) {}
        }

        return PopScope(
          canPop: !canGoUp && !Navigator.canPop(context),
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (canGoUp) {
              context.read<BrowserBloc>().add(NavigateUp());
            } else if (Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
          child: Scaffold(
            backgroundColor: colors.bgPrimary,
            appBar: AppBar(
              backgroundColor: colors.bgPrimary,
              elevation: 0,
              leading: canGoUp
                  ? IconButton(
                      icon: Icon(Icons.arrow_back_rounded,
                          color: colors.textPrimary),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        context.read<BrowserBloc>().add(NavigateUp());
                      },
                    )
                  : IconButton(
                      icon: const Icon(Icons.menu_rounded),
                      onPressed: () => MobileShell.of(context)?.openDrawer(),
                    ),
              title: Text(
                widget.category != null
                    ? '${widget.category![0].toUpperCase()}${widget.category!.substring(1)}'
                    : (currentFolderName ?? 'Files'),
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              actions: [
                IconButton(
                  icon: Icon(
                      state.isGridView
                          ? Icons.view_list_rounded
                          : Icons.grid_view_rounded,
                      color: colors.textPrimary),
                  tooltip: state.isGridView ? 'List View' : 'Grid View',
                  onPressed: () =>
                      context.read<BrowserBloc>().add(ToggleViewMode()),
                ),
                IconButton(
                  icon: Icon(Icons.sort_rounded, color: colors.textPrimary),
                  tooltip: 'Sort & Filter',
                  onPressed: () => BrowserDialogs.showSortSheet(context, state),
                ),
              ],
            ),
            body: Stack(
              children: [
                Column(
                  children: [
                    // Search field
                    AppSearchField(
                      controller: _searchCtrl,
                      hintText: 'Search files and folders...',
                      onChanged: (q) => context
                          .read<BrowserBloc>()
                          .add(SearchQueryChanged(q)),
                    ),

                    // Category Pills (only displayed at root directory)
                    if (widget.category == null &&
                        state.currentFolderId == null)
                      _buildCategoryFilter(state, colors),

                    // Main content area
                    Expanded(
                      child: (state.isLoading &&
                              state.folders.isEmpty &&
                              state.files.isEmpty)
                          ? const Center(child: CircularProgressIndicator())
                          : _buildContent(state),
                    ),

                    // Batch selection action bar
                    if (state.isMultiSelect)
                      Builder(builder: (ctx) {
                        final visibleFolderIds =
                            state.folders.map((f) => f.id).toSet();
                        final visibleFileIds =
                            state.files.map((f) => f.fileId).toSet();
                        final totalVisible =
                            visibleFolderIds.length + visibleFileIds.length;
                        final isAllSelected = totalVisible > 0 &&
                            visibleFolderIds
                                .every(state.selectedFolderIds.contains) &&
                            visibleFileIds
                                .every(state.selectedFileIds.contains);
                        final selectedCount = state.selectedFolderIds.length +
                            state.selectedFileIds.length;

                        return AppBatchActionBar(
                          selectedCount: selectedCount,
                          isAllSelected: isAllSelected,
                          onClearSelection: () =>
                              context.read<BrowserBloc>().add(ClearSelection()),
                          onToggleSelectAll: () => context
                              .read<BrowserBloc>()
                              .add(ToggleSelectAll(selectAll: !isAllSelected)),
                          onDownload: () =>
                              BrowserBatchActions.handleBatchDownload(
                                  context, state),
                          onRestore: _canRestoreFromCurrentFolder(state)
                              ? () => BrowserBatchActions.handleBatchRestore(
                                  context, state)
                              : null,
                          onDelete: () => BrowserBatchActions.handleBatchDelete(
                              context, state),
                          onMove: () =>
                              context.read<BrowserBloc>().add(SetClipboard(
                                    mode: ClipboardMode.move,
                                    fileIds: state.selectedFileIds,
                                    folderIds: state.selectedFolderIds,
                                    sourceFolderId: state.currentFolderId,
                                  )),
                          onCopy: () =>
                              context.read<BrowserBloc>().add(SetClipboard(
                                    mode: ClipboardMode.copy,
                                    fileIds: state.selectedFileIds,
                                    folderIds: state.selectedFolderIds,
                                    sourceFolderId: state.currentFolderId,
                                  )),
                        );
                      }),
                  ],
                ),

                // Floating non-shifting clipboard overlay bar
                if (state.hasClipboard)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: state.isMultiSelect ? 76 : 16,
                    child: BrowserFloatingClipboardBar(
                      state: state,
                      onCancel: () =>
                          context.read<BrowserBloc>().add(ClearClipboard()),
                      onPaste: () => context
                          .read<BrowserBloc>()
                          .add(PasteClipboard(state.currentFolderId)),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Whether the current folder sits inside a root `Backup` tree.
  ///
  /// Uses every indexed folder rather than [state.folders], which only holds
  /// direct children of the current directory and cannot resolve its ancestor
  /// chain to the backup source.
  bool _canRestoreFromCurrentFolder(BrowserState state) {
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

  /// Builds horizontal scrollable category filter pills.
  Widget _buildCategoryFilter(BrowserState state, AppColorsExtension colors) {
    const categories = [
      ('All', null),
      ('Images', AppConstants.categoryImages),
      ('Videos', AppConstants.categoryVideos),
      ('Docs', AppConstants.categoryDocuments),
      ('Audio', AppConstants.categoryAudio),
      ('Archives', AppConstants.categoryArchives),
    ];

    return SizedBox(
      height: 44,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
              context.read<BrowserBloc>().add(LoadDirectory(
                    folderId: state.currentFolderId,
                    category: cat,
                  ));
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

  /// Builds directory files & folders content list or grid.
  Widget _buildContent(BrowserState state) {
    if (state.folders.isEmpty && state.files.isEmpty) {
      if (state.isOffline && state.errorMessage == 'No internet connection') {
        return AppEmptyState(
          icon: Icons.wifi_off_rounded,
          title: 'No internet connection',
          subtitle: 'Connect to the internet to load this folder.',
          buttonText: 'Retry',
          onAction: () => context.read<BrowserBloc>().add(LoadDirectory(
                folderId: state.currentFolderId,
                category: state.category,
              )),
        );
      }
      return const AppEmptyState(
        icon: Icons.folder_open_rounded,
        title: 'Folder is empty',
        subtitle: 'Upload files or create subfolders to get started.',
      );
    }

    if (state.isGridView) {
      return BrowserGridContent(
        state: state,
        onToggleSelection: (id, {required isFolder}) => context
            .read<BrowserBloc>()
            .add(ToggleItemSelection(id, isFolder: isFolder)),
        onOpenFolder: (id) =>
            context.read<BrowserBloc>().add(LoadDirectory(folderId: id)),
      );
    }

    final isMove = state.clipboardMode == ClipboardMode.move;
    bool isCutFolder(String id) =>
        isMove && state.clipboardFolderIds.contains(id);
    bool isCutFile(String id) => isMove && state.clipboardFileIds.contains(id);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
      children: [
        if (state.folders.isNotEmpty) ...[
          const AppSectionLabel(label: 'Folders'),
          ...state.folders.map((folder) {
            final isSelected = state.selectedFolderIds.contains(folder.id);
            final isCut = isCutFolder(folder.id);
            final tile = AppFolderTile(
              folder: folder,
              itemCount: state.folderItemCounts[folder.id] ?? 0,
              isSelected: isSelected,
              isSelectionMode: state.isMultiSelect,
              onTap: () {
                if (state.isMultiSelect) {
                  context
                      .read<BrowserBloc>()
                      .add(ToggleItemSelection(folder.id, isFolder: true));
                } else {
                  context
                      .read<BrowserBloc>()
                      .add(LoadDirectory(folderId: folder.id));
                }
              },
              onLongPress: () {
                if (!state.isMultiSelect) {
                  context
                      .read<BrowserBloc>()
                      .add(ToggleItemSelection(folder.id, isFolder: true));
                }
              },
              onActionTap: () =>
                  BrowserDialogs.showFolderDetail(context, folder),
            );
            if (isCut) {
              return Opacity(opacity: 0.45, child: tile);
            }
            return tile;
          }),
          const SizedBox(height: 12),
        ],
        if (state.files.isNotEmpty) ...[
          const AppSectionLabel(label: 'Files'),
          ...state.files.map((file) {
            final isSelected = state.selectedFileIds.contains(file.fileId);
            final isCut = isCutFile(file.fileId);
            final tile = AppFileTile(
              file: file,
              heroPrefix: 'browser',
              isSelected: isSelected,
              isSelectionMode: state.isMultiSelect,
              onTap: () {
                if (state.isMultiSelect) {
                  context
                      .read<BrowserBloc>()
                      .add(ToggleItemSelection(file.fileId, isFolder: false));
                } else if (ImageViewerCacheService.isImageRecord(file)) {
                  final images = state.files
                      .where(ImageViewerCacheService.isImageRecord)
                      .toList();
                  final initialIndex =
                      images.indexWhere((img) => img.fileId == file.fileId);
                  ImageViewerScreen.open(
                    context,
                    images: images,
                    initialIndex: initialIndex >= 0 ? initialIndex : 0,
                    heroPrefix: 'browser',
                  );
                } else if (VideoPlayerScreen.isVideoRecord(file)) {
                  final videos = state.files
                      .where(VideoPlayerScreen.isVideoRecord)
                      .toList();
                  final initialIndex =
                      videos.indexWhere((vid) => vid.fileId == file.fileId);
                  VideoPlayerScreen.open(
                    context,
                    videos: videos,
                    initialIndex: initialIndex >= 0 ? initialIndex : 0,
                    heroPrefix: 'browser',
                  );
                } else if (AudioPlayerScreen.isAudioRecord(file)) {
                  final tracks = state.files
                      .where(AudioPlayerScreen.isAudioRecord)
                      .toList();
                  final initialIndex =
                      tracks.indexWhere((t) => t.fileId == file.fileId);
                  AudioPlayerScreen.open(
                    context,
                    tracks: tracks,
                    initialIndex: initialIndex >= 0 ? initialIndex : 0,
                    heroPrefix: 'browser',
                  );
                } else if (DocumentViewerCacheService.isDocumentRecord(file)) {
                  DocumentViewerScreen.open(context, file: file);
                } else {
                  BrowserDialogs.showFileDetail(context, file);
                }
              },
              onLongPress: () {
                if (!state.isMultiSelect) {
                  context
                      .read<BrowserBloc>()
                      .add(ToggleItemSelection(file.fileId, isFolder: false));
                }
              },
              onActionTap: () => BrowserDialogs.showFileDetail(context, file),
            );
            if (isCut) {
              return Opacity(opacity: 0.45, child: tile);
            }
            return tile;
          }),
        ] else if (state.isLoading) ...[
          const AppSectionLabel(label: 'Files'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context)
                      .extension<AppColorsExtension>()
                      ?.accentPrimary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
