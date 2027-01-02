/*
 * File: browser_table_content.dart
 * Description: Dense sortable desktop table renderer for BrowserScreen list mode on expanded and large viewports.
 */

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_data_table_header.dart';
import 'package:telstorage/shared/widgets/thumbnail_widget.dart';
import '../viewmodel/browser_view_model.dart';

/// Multi-column desktop table for folders and files in BrowserScreen.
class BrowserTableContent extends StatelessWidget {
  /// Current browser state.
  final BrowserState state;

  /// Callback invoked when user opens a folder.
  final ValueChanged<String> onOpenFolder;

  /// Callback invoked when user opens a file.
  final ValueChanged<FileRecord> onOpenFile;

  /// Callback invoked when user requests folder details/actions.
  final ValueChanged<FolderRecord> onFolderAction;

  /// Callback invoked when user requests file details/inspector.
  final ValueChanged<FileRecord> onFileAction;

  /// Callback invoked to toggle multi-selection for an item.
  final void Function(String id, {required bool isFolder}) onToggleSelection;

  /// Callback invoked when clicking a sortable column header.
  final ValueChanged<BrowserSortOption> onSort;

  /// Constructs BrowserTableContent.
  const BrowserTableContent({
    super.key,
    required this.state,
    required this.onOpenFolder,
    required this.onOpenFile,
    required this.onFolderAction,
    required this.onFileAction,
    required this.onToggleSelection,
    required this.onSort,
  });

  /// Short category label for table badge display.
  String _categoryLabel(FileRecord file) {
    final mime = file.mimeType.toLowerCase();
    if (mime.startsWith('image/')) return 'Image';
    if (mime.startsWith('video/')) return 'Video';
    if (mime.startsWith('audio/')) return 'Audio';
    if (mime.contains('pdf')) return 'PDF';
    if (mime.contains('zip') || mime.contains('tar') || mime.contains('rar')) {
      return 'Archive';
    }
    return 'Document';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final isMove = state.clipboardMode == ClipboardMode.move;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 80),
      child: Material(
        color: colors.bgSurface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.borderSubtle),
        ),
        child: Column(
          children: [
            DesktopDataTableHeader(
              columns: [
                DesktopTableColumn(
                  label: 'Name',
                  flex: 5,
                  sortAscending: state.sortOption == BrowserSortOption.name
                      ? state.sortAscending
                      : null,
                  onTap: () => onSort(BrowserSortOption.name),
                ),
                const DesktopTableColumn(label: 'Type', flex: 2),
                DesktopTableColumn(
                  label: 'Size',
                  flex: 2,
                  sortAscending: state.sortOption == BrowserSortOption.size
                      ? state.sortAscending
                      : null,
                  onTap: () => onSort(BrowserSortOption.size),
                ),
                DesktopTableColumn(
                  label: 'Modified',
                  flex: 2,
                  sortAscending: state.sortOption == BrowserSortOption.date
                      ? state.sortAscending
                      : null,
                  onTap: () => onSort(BrowserSortOption.date),
                ),
                const DesktopTableColumn(
                  label: 'Actions',
                  width: 84,
                  textAlign: TextAlign.right,
                ),
              ],
            ),
            Expanded(
              child: ListView.builder(
                itemCount: state.folders.length + state.files.length,
                itemBuilder: (ctx, index) {
                  if (index < state.folders.length) {
                    final folder = state.folders[index];
                    final isSelected =
                        state.selectedFolderIds.contains(folder.id);
                    final isCut =
                        isMove && state.clipboardFolderIds.contains(folder.id);
                    final row = _buildFolderRow(
                      colors,
                      folder,
                      itemCount: state.folderItemCounts[folder.id] ?? 0,
                      isSelected: isSelected,
                    );
                    return isCut ? Opacity(opacity: 0.45, child: row) : row;
                  }

                  final file = state.files[index - state.folders.length];
                  final isSelected =
                      state.selectedFileIds.contains(file.fileId);
                  final isCut =
                      isMove && state.clipboardFileIds.contains(file.fileId);
                  final row = _buildFileRow(
                    colors,
                    file,
                    isSelected: isSelected,
                  );
                  return isCut ? Opacity(opacity: 0.45, child: row) : row;
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Renders a folder row inside the desktop table.
  Widget _buildFolderRow(
    AppColorsExtension colors,
    FolderRecord folder, {
    required int itemCount,
    required bool isSelected,
  }) {
    final dateStr = DateFormat('dd MMM yyyy').format(folder.createdAt);
    return Material(
      color: isSelected
          ? colors.accentPrimary.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (state.isMultiSelect) {
            onToggleSelection(folder.id, isFolder: true);
          } else {
            onOpenFolder(folder.id);
          }
        },
        onLongPress: () => onToggleSelection(folder.id, isFolder: true),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.borderSubtle),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: colors.fileFolderBg,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.folder_rounded,
                        color: colors.fileFolder,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        folder.name,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'Folder',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  '$itemCount items',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  dateStr,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              SizedBox(
                width: 84,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: 'Folder actions',
                    icon: Icon(
                      AppIcons.moreVert,
                      color: colors.textSecondary,
                      size: 18,
                    ),
                    onPressed: () => onFolderAction(folder),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Renders a file row inside the desktop table.
  Widget _buildFileRow(
    AppColorsExtension colors,
    FileRecord file, {
    required bool isSelected,
  }) {
    final dateStr = DateFormat('dd MMM yyyy').format(file.uploadedAt);
    return Material(
      color: isSelected
          ? colors.accentPrimary.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (state.isMultiSelect) {
            onToggleSelection(file.fileId, isFolder: false);
          } else {
            onOpenFile(file);
          }
        },
        onLongPress: () => onToggleSelection(file.fileId, isFolder: false),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.borderSubtle),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: ThumbnailWidget(file: file, width: 34, height: 34),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        file.name,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  _categoryLabel(file),
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  file.formattedSize,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  dateStr,
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
              ),
              SizedBox(
                width: 84,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: 'Inspect file',
                    icon: Icon(
                      Icons.info_outline_rounded,
                      color: colors.textSecondary,
                      size: 18,
                    ),
                    onPressed: () => onFileAction(file),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
