/*
 * File: browser_desktop_toolbar.dart
 * Description: Desktop header toolbar for BrowserScreen with clickable breadcrumbs, inline search, view/sort toggles, and inspector trigger.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_page_header.dart';
import 'package:telstorage/shared/widgets/app_search_field.dart';
import '../viewmodel/browser_view_model.dart';

/// Slim top toolbar rendered on medium+ viewports in BrowserScreen.
class BrowserDesktopToolbar extends StatelessWidget {
  /// Current BrowserState.
  final BrowserState state;

  /// Optional locked category when screen was opened directly for a category.
  final String? fixedCategory;

  /// Text controller driving inline search.
  final TextEditingController searchCtrl;

  /// Whether the right-side File Inspector pane is currently visible.
  final bool showInspectorToggle;

  /// Whether the inspector pane is currently open.
  final bool isInspectorOpen;

  /// Callback invoked when search query changes.
  final ValueChanged<String> onSearchChanged;

  /// Callback invoked when navigating to a breadcrumb folder ID (null = root).
  final ValueChanged<String?> onNavigateFolder;

  /// Callback invoked to toggle grid vs table/list view.
  final VoidCallback onToggleView;

  /// Callback invoked to open sort & grouping modal.
  final VoidCallback onOpenSort;

  /// Callback invoked to toggle the docked inspector pane.
  final VoidCallback onToggleInspector;

  /// Constructs BrowserDesktopToolbar.
  const BrowserDesktopToolbar({
    super.key,
    required this.state,
    this.fixedCategory,
    required this.searchCtrl,
    this.showInspectorToggle = false,
    this.isInspectorOpen = false,
    required this.onSearchChanged,
    required this.onNavigateFolder,
    required this.onToggleView,
    required this.onOpenSort,
    required this.onToggleInspector,
  });

  /// Resolves ancestor breadcrumb chain from root to [folderId].
  List<FolderRecord> _resolveBreadcrumbs(String? folderId) {
    if (folderId == null || !ServiceLocator.instance.isInitialized) {
      return const [];
    }
    final chain = <FolderRecord>[];
    final visited = <String>{};
    String? cursor = folderId;
    while (cursor != null && visited.add(cursor)) {
      FolderRecord? folder;
      try {
        folder = ServiceLocator.instance.storageRepository.getFolder(cursor);
      } catch (_) {
        folder = null;
      }
      if (folder == null) break;
      chain.add(folder);
      cursor = folder.parentId;
    }
    return chain.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final breadcrumbs = _resolveBreadcrumbs(state.currentFolderId);
    final rootLabel = fixedCategory != null
        ? '${fixedCategory![0].toUpperCase()}${fixedCategory!.substring(1)}'
        : (state.category != null
            ? '${state.category![0].toUpperCase()}${state.category!.substring(1)}'
            : 'Files');

    return DesktopPageHeader(
      leading: _buildBreadcrumbs(colors, rootLabel, breadcrumbs),
      center: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: AppSearchField(
          controller: searchCtrl,
          hintText: 'Search files and folders...',
          margin: EdgeInsets.zero,
          height: 40,
          onChanged: onSearchChanged,
        ),
      ),
      actions: [
        IconButton(
          tooltip: state.isGridView ? 'Table View' : 'Grid View',
          icon: Icon(
            state.isGridView
                ? Icons.view_list_rounded
                : Icons.grid_view_rounded,
            color: colors.textPrimary,
          ),
          onPressed: onToggleView,
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Sort & Filter',
          icon: Icon(Icons.sort_rounded, color: colors.textPrimary),
          onPressed: onOpenSort,
        ),
        if (showInspectorToggle) ...[
          const SizedBox(width: 4),
          IconButton(
            tooltip: isInspectorOpen ? 'Hide Inspector' : 'Show Inspector',
            icon: Icon(
              isInspectorOpen ? Icons.info_rounded : Icons.info_outline_rounded,
              color: isInspectorOpen ? colors.brandPrimary : colors.textPrimary,
            ),
            onPressed: onToggleInspector,
          ),
        ],
      ],
    );
  }

  /// Renders horizontal clickable breadcrumb trail.
  Widget _buildBreadcrumbs(
    AppColorsExtension colors,
    String rootLabel,
    List<FolderRecord> chain,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _BreadcrumbSegment(
            label: rootLabel,
            isActive: chain.isEmpty,
            onTap: chain.isEmpty ? null : () => onNavigateFolder(null),
          ),
          for (var i = 0; i < chain.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.textTertiary,
              ),
            ),
            _BreadcrumbSegment(
              label: chain[i].name,
              isActive: i == chain.length - 1,
              onTap: i == chain.length - 1
                  ? null
                  : () => onNavigateFolder(chain[i].id),
            ),
          ],
        ],
      ),
    );
  }
}

/// Clickable segment inside [BrowserDesktopToolbar] breadcrumbs.
class _BreadcrumbSegment extends StatelessWidget {
  /// Display label for the directory.
  final String label;

  /// True for the terminal current folder segment.
  final bool isActive;

  /// Optional tap callback for navigating to an ancestor directory.
  final VoidCallback? onTap;

  /// Constructs _BreadcrumbSegment.
  const _BreadcrumbSegment({
    required this.label,
    required this.isActive,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final text = Text(
      label,
      style: TextStyle(
        color: isActive ? colors.textPrimary : colors.textSecondary,
        fontSize: isActive ? 17 : 14,
        fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    if (onTap == null) return text;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: text,
        ),
      ),
    );
  }
}
