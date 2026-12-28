/*
 * File: browser_list_content.dart
 * Description: Compact list view renderer for BrowserScreen displaying folders and files using shared list tiles.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/shared/widgets/tiles/app_file_tile.dart';
import 'package:telstorage/shared/widgets/tiles/app_folder_tile.dart';
import 'package:telstorage/shared/widgets/typography/app_section_label.dart';
import '../viewmodel/browser_view_model.dart';
import 'browser_dialogs.dart';

/// Compact mobile list presentation for BrowserScreen folders and files.
class BrowserListContent extends StatelessWidget {
  /// Current browser state.
  final BrowserState state;

  /// Callback invoked to open a folder by ID.
  final ValueChanged<String> onOpenFolder;

  /// Callback invoked to open a file preview/viewer.
  final ValueChanged<FileRecord> onOpenFile;

  /// Callback invoked to inspect file actions.
  final ValueChanged<FileRecord> onInspectFile;

  /// Callback invoked to toggle selection for a file or folder.
  final void Function(String id, {required bool isFolder}) onToggleSelection;

  /// Constructs BrowserListContent.
  const BrowserListContent({
    super.key,
    required this.state,
    required this.onOpenFolder,
    required this.onOpenFile,
    required this.onInspectFile,
    required this.onToggleSelection,
  });

  @override
  Widget build(BuildContext context) {
    final isMove = state.clipboardMode == ClipboardMode.move;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
      children: [
        if (state.folders.isNotEmpty) ...[
          const AppSectionLabel(label: 'Folders'),
          ...state.folders.map((folder) {
            final isCut =
                isMove && state.clipboardFolderIds.contains(folder.id);
            final tile = AppFolderTile(
              folder: folder,
              itemCount: state.folderItemCounts[folder.id] ?? 0,
              isSelected: state.selectedFolderIds.contains(folder.id),
              isSelectionMode: state.isMultiSelect,
              onTap: () => state.isMultiSelect
                  ? onToggleSelection(folder.id, isFolder: true)
                  : onOpenFolder(folder.id),
              onLongPress: () => !state.isMultiSelect
                  ? onToggleSelection(folder.id, isFolder: true)
                  : null,
              onActionTap: () =>
                  BrowserDialogs.showFolderDetail(context, folder),
            );
            return isCut ? Opacity(opacity: 0.45, child: tile) : tile;
          }),
          const SizedBox(height: 12),
        ],
        if (state.files.isNotEmpty) ...[
          const AppSectionLabel(label: 'Files'),
          ...state.files.map((file) {
            final isCut =
                isMove && state.clipboardFileIds.contains(file.fileId);
            final tile = AppFileTile(
              file: file,
              heroPrefix: 'browser',
              isSelected: state.selectedFileIds.contains(file.fileId),
              isSelectionMode: state.isMultiSelect,
              onTap: () => state.isMultiSelect
                  ? onToggleSelection(file.fileId, isFolder: false)
                  : onOpenFile(file),
              onLongPress: () => !state.isMultiSelect
                  ? onToggleSelection(file.fileId, isFolder: false)
                  : null,
              onActionTap: () => onInspectFile(file),
            );
            return isCut ? Opacity(opacity: 0.45, child: tile) : tile;
          }),
        ],
      ],
    );
  }
}
