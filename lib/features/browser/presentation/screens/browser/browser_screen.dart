/*
 * File: browser_screen.dart
 * Description: Adaptive file and folder browser with mobile layout, desktop breadcrumb toolbar, table view, and docked file inspector.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';
import 'package:telstorage/shared/widgets/app_search_field.dart';
import 'package:telstorage/shared/widgets/dialogs/app_dialogs.dart';
import 'package:telstorage/shared/widgets/feedback/app_empty_state.dart';
import 'package:telstorage/shared/widgets/mobile_shell.dart';
import 'viewmodel/browser_view_model.dart';
import 'viewmodel/browser_filter_helper.dart';
import 'widgets/browser_desktop_toolbar.dart';
import 'widgets/browser_dialogs.dart';
import 'widgets/browser_floating_clipboard_bar.dart';
import 'widgets/browser_grid_content.dart';
import 'widgets/browser_inspector_pane.dart';
import 'widgets/browser_list_content.dart';
import 'widgets/browser_screen_helpers.dart';
import 'widgets/browser_table_content.dart';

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

/// State controller for BrowserScreen handling search, adaptive layout, and inspector state.
class _BrowserScreenState extends State<BrowserScreen> {
  /// Search input text controller.
  final TextEditingController _searchCtrl = TextEditingController();

  /// Currently inspected file in the large-desktop right inspector pane.
  FileRecord? _inspectedFile;

  /// Whether the right inspector pane is manually shown on large desktops.
  bool _showInspector = false;

  @override
  void initState() {
    super.initState();
    context.read<BrowserBloc>().add(
          LoadDirectory(
            folderId: widget.currentFolderId,
            category: widget.category,
          ),
        );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Opens the docked inspector pane on large desktop or adaptive modal elsewhere.
  void _inspectFile(FileRecord file) {
    if (context.isLargeDesktop) {
      setState(() {
        _inspectedFile = file;
        _showInspector = true;
      });
    } else {
      BrowserDialogs.showFileDetail(context, file);
    }
  }

  /// Triggers file download with conflict verification on native platforms.
  Future<void> _downloadFile(FileRecord file) async {
    var policy = DownloadConflictPolicy.overwrite;
    if (!kIsWeb) {
      final hasConflict =
          await ServiceLocator.instance.downloadQueue.checkFileConflict(file);
      if (hasConflict && mounted) {
        final decision = await AppDialogs.showFileConflictDialog(
          context,
          fileName: file.name,
        );
        if (decision == null ||
            decision.policy == DownloadConflictPolicy.skip) {
          return;
        }
        policy = decision.policy;
      }
    }
    if (mounted) {
      context.read<BrowserBloc>().add(EnqueueDownload(file, policy: policy));
    }
  }

  /// Builds the compact mobile AppBar.
  PreferredSizeWidget _buildMobileAppBar(
    BuildContext context,
    BrowserState state,
    AppColorsExtension colors, {
    required bool canGoUp,
    required String? currentFolderName,
  }) {
    final titleText = widget.category != null
        ? '${widget.category![0].toUpperCase()}${widget.category!.substring(1)}'
        : (currentFolderName ?? 'Files');
    return AppBar(
      backgroundColor: colors.bgPrimary,
      elevation: 0,
      leading: canGoUp
          ? IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: colors.textPrimary),
              onPressed: () {
                HapticFeedback.lightImpact();
                context.read<BrowserBloc>().add(NavigateUp());
              },
            )
          : IconButton(
              icon: const Icon(Icons.menu_rounded),
              onPressed: () => MobileShell.of(context)?.openDrawer(),
            ),
      title: Text(titleText, style: Theme.of(context).textTheme.headlineMedium),
      actions: [
        IconButton(
          icon: Icon(
            state.isGridView
                ? Icons.view_list_rounded
                : Icons.grid_view_rounded,
            color: colors.textPrimary,
          ),
          tooltip: state.isGridView ? 'List View' : 'Grid View',
          onPressed: () => context.read<BrowserBloc>().add(ToggleViewMode()),
        ),
        IconButton(
          icon: Icon(Icons.sort_rounded, color: colors.textPrimary),
          tooltip: 'Sort & Filter',
          onPressed: () => BrowserDialogs.showSortSheet(context, state),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final isDesktopChrome = context.isDesktopChrome;
    final isExpanded = context.isExpandedLayout;
    final isLargeDesktop = context.isLargeDesktop;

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
        final currentFolderName = _resolveFolderName(state.currentFolderId);
        final activeInspected = _resolveInspectedFile(state);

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
            appBar: isDesktopChrome
                ? null
                : _buildMobileAppBar(
                    context,
                    state,
                    colors,
                    canGoUp: canGoUp,
                    currentFolderName: currentFolderName,
                  ),
            body: Column(
              children: [
                if (isDesktopChrome)
                  BrowserDesktopToolbar(
                    state: state,
                    breadcrumbs: _resolveBreadcrumbs(state.currentFolderId),
                    fixedCategory: widget.category,
                    searchCtrl: _searchCtrl,
                    showInspectorToggle: isLargeDesktop,
                    isInspectorOpen: _showInspector,
                    onSearchChanged: (q) =>
                        context.read<BrowserBloc>().add(SearchQueryChanged(q)),
                    onNavigateFolder: (folderId) => context
                        .read<BrowserBloc>()
                        .add(LoadDirectory(folderId: folderId)),
                    onToggleView: () =>
                        context.read<BrowserBloc>().add(ToggleViewMode()),
                    onOpenSort: () =>
                        BrowserDialogs.showSortSheet(context, state),
                    onToggleInspector: () =>
                        setState(() => _showInspector = !_showInspector),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMainPane(
                          context,
                          state,
                          isDesktopChrome: isDesktopChrome,
                          isExpanded: isExpanded,
                        ),
                      ),
                      if (isLargeDesktop && _showInspector)
                        BrowserInspectorPane(
                          file: activeInspected,
                          onClose: () => setState(() => _showInspector = false),
                          onOpen: (f) => BrowserScreenHelpers.openFile(
                            context,
                            file: f,
                            allFiles: state.files,
                            onFallback: _inspectFile,
                          ),
                          onDownload: _downloadFile,
                          onShare: (f) =>
                              BrowserDialogs.showShareSheet(context, f),
                          onRename: (f) =>
                              BrowserDialogs.renameFile(context, f),
                          onMove: (f) => context.read<BrowserBloc>().add(
                                SetClipboard(
                                  mode: ClipboardMode.move,
                                  fileIds: {f.fileId},
                                  folderIds: {},
                                  sourceFolderId: f.folderId,
                                ),
                              ),
                          onCopy: (f) => context.read<BrowserBloc>().add(
                                SetClipboard(
                                  mode: ClipboardMode.copy,
                                  fileIds: {f.fileId},
                                  folderIds: {},
                                  sourceFolderId: f.folderId,
                                ),
                              ),
                          onDelete: (f) async {
                            await BrowserDialogs.deleteFile(context, f);
                            if (mounted && _inspectedFile?.fileId == f.fileId) {
                              setState(() => _inspectedFile = null);
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Resolves display title for the active folder ID.
  String? _resolveFolderName(String? folderId) {
    if (folderId == null) return null;
    try {
      if (ServiceLocator.instance.isInitialized) {
        return ServiceLocator.instance.storageRepository
            .getFolder(folderId)
            ?.name;
      }
    } catch (_) {}
    return null;
  }

  /// Resolves all known folders from storage for hierarchy checks.
  List<FolderRecord> _resolveAllFolders() {
    try {
      return ServiceLocator.instance.storageRepository.currentFolders;
    } catch (_) {
      return const [];
    }
  }

  /// Resolves root-to-[folderId] ancestor chain for desktop breadcrumbs.
  List<FolderRecord> _resolveBreadcrumbs(String? folderId) {
    if (folderId == null) return const [];
    try {
      if (!ServiceLocator.instance.isInitialized) return const [];
      return BrowserFilterHelper.resolveBreadcrumbs(
        ServiceLocator.instance.storageRepository,
        folderId,
      );
    } catch (_) {
      return const [];
    }
  }

  /// Keeps inspector record synced with updated file list in state.
  FileRecord? _resolveInspectedFile(BrowserState state) {
    final target = _inspectedFile;
    if (target == null) return null;
    for (final file in state.files) {
      if (file.fileId == target.fileId) return file;
    }
    return null;
  }

  /// Builds the central browser body with search, filters, content, batch bar, and clipboard bar.
  Widget _buildMainPane(
    BuildContext context,
    BrowserState state, {
    required bool isDesktopChrome,
    required bool isExpanded,
  }) {
    return Stack(
      children: [
        Column(
          children: [
            if (!isDesktopChrome)
              AppSearchField(
                controller: _searchCtrl,
                hintText: 'Search files and folders...',
                onChanged: (q) =>
                    context.read<BrowserBloc>().add(SearchQueryChanged(q)),
              ),
            if (widget.category == null && state.currentFolderId == null)
              BrowserCategoryFilterBar(
                state: state,
                isDesktopChrome: isDesktopChrome,
              ),
            Expanded(
              child: (state.isLoading &&
                      state.folders.isEmpty &&
                      state.files.isEmpty)
                  ? const Center(child: CircularProgressIndicator())
                  : _buildContent(state, isExpanded: isExpanded),
            ),
            if (state.isMultiSelect)
              BrowserScreenHelpers.buildBatchBar(
                context,
                state,
                allFolders: _resolveAllFolders(),
              ),
          ],
        ),
        if (state.hasClipboard)
          Positioned(
            left: 16,
            right: 16,
            bottom: state.isMultiSelect ? 76 : 16,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: BrowserFloatingClipboardBar(
                  state: state,
                  onCancel: () =>
                      context.read<BrowserBloc>().add(ClearClipboard()),
                  onPaste: () => context
                      .read<BrowserBloc>()
                      .add(PasteClipboard(state.currentFolderId)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Builds directory files and folders in grid, desktop table, or compact list mode.
  Widget _buildContent(BrowserState state, {required bool isExpanded}) {
    if (state.folders.isEmpty && state.files.isEmpty) {
      if (state.isOffline && state.errorMessage == 'No internet connection') {
        return AppEmptyState(
          icon: Icons.wifi_off_rounded,
          title: 'No internet connection',
          subtitle: 'Connect to the internet to load this folder.',
          buttonText: 'Retry',
          onAction: () => context.read<BrowserBloc>().add(
                LoadDirectory(
                  folderId: state.currentFolderId,
                  category: state.category,
                ),
              ),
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
        onInspectFile: _inspectFile,
      );
    }

    void open(FileRecord file) => BrowserScreenHelpers.openFile(
          context,
          file: file,
          allFiles: state.files,
          onFallback: _inspectFile,
        );

    if (isExpanded) {
      return BrowserTableContent(
        state: state,
        onOpenFolder: (id) =>
            context.read<BrowserBloc>().add(LoadDirectory(folderId: id)),
        onOpenFile: open,
        onFolderAction: (folder) =>
            BrowserDialogs.showFolderDetail(context, folder),
        onFileAction: _inspectFile,
        onToggleSelection: (id, {required isFolder}) => context
            .read<BrowserBloc>()
            .add(ToggleItemSelection(id, isFolder: isFolder)),
        onSort: (opt) =>
            context.read<BrowserBloc>().add(SortOptionChanged(opt)),
      );
    }

    return BrowserListContent(
      state: state,
      onOpenFolder: (id) =>
          context.read<BrowserBloc>().add(LoadDirectory(folderId: id)),
      onOpenFile: open,
      onInspectFile: _inspectFile,
      onToggleSelection: (id, {required isFolder}) => context
          .read<BrowserBloc>()
          .add(ToggleItemSelection(id, isFolder: isFolder)),
    );
  }
}
