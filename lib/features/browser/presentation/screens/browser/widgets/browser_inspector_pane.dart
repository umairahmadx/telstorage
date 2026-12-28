/*
 * File: browser_inspector_pane.dart
 * Description: Docked right-side File Inspector pane displayed on large desktop viewports inside BrowserScreen.
 */

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/thumbnail_widget.dart';

/// Docked 320px right-side file inspector panel showing preview, metadata, and quick actions.
class BrowserInspectorPane extends StatelessWidget {
  /// Currently inspected file, or null when no file is selected.
  final FileRecord? file;

  /// Callback to close the inspector pane.
  final VoidCallback onClose;

  /// Callback to open file preview/viewer.
  final ValueChanged<FileRecord> onOpen;

  /// Callback to trigger file download.
  final ValueChanged<FileRecord> onDownload;

  /// Callback to open web share link modal.
  final ValueChanged<FileRecord> onShare;

  /// Callback to trigger rename dialog.
  final ValueChanged<FileRecord> onRename;

  /// Callback to stage file for move.
  final ValueChanged<FileRecord> onMove;

  /// Callback to stage file for copy.
  final ValueChanged<FileRecord> onCopy;

  /// Callback to delete file after confirmation.
  final ValueChanged<FileRecord> onDelete;

  /// Constructs BrowserInspectorPane.
  const BrowserInspectorPane({
    super.key,
    required this.file,
    required this.onClose,
    required this.onOpen,
    required this.onDownload,
    required this.onShare,
    required this.onRename,
    required this.onMove,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final currentFile = file;

    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: colors.bgPrimary,
        border: Border(
          left: BorderSide(color: colors.borderSubtle),
        ),
      ),
      child: currentFile == null
          ? _buildEmptyState(colors)
          : _buildFileDetails(context, colors, currentFile),
    );
  }

  /// Placeholder state when the inspector is open without an active file.
  Widget _buildEmptyState(AppColorsExtension colors) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Details',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close Inspector',
                icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                onPressed: onClose,
              ),
            ],
          ),
        ),
        Divider(color: colors.borderSubtle),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 36,
                    color: colors.textTertiary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Select a file to inspect',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Click the info or menu button on any file to preview metadata and quick actions.',
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Detailed file preview, metadata grid, and action list.
  Widget _buildFileDetails(
    BuildContext context,
    AppColorsExtension colors,
    FileRecord target,
  ) {
    final dateStr = DateFormat('dd MMM yyyy').format(target.uploadedAt);
    final ext = target.name.contains('.')
        ? target.name.split('.').last.toUpperCase()
        : 'FILE';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  target.name,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'Close Inspector',
                icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                onPressed: onClose,
              ),
            ],
          ),
        ),
        Divider(color: colors.borderSubtle),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                height: 170,
                decoration: BoxDecoration(
                  color: colors.bgSurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: ThumbnailWidget(
                  file: target,
                  width: double.infinity,
                  height: 170,
                ),
              ),
              const SizedBox(height: 20),
              _buildMetaGrid(colors, target, ext, dateStr),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => onDownload(target),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Download'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.accentPrimary,
                        foregroundColor: colors.bgPrimary,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => onShare(target),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Share'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(color: colors.borderSubtle),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(color: colors.borderSubtle),
              const SizedBox(height: 8),
              _InspectorActionTile(
                icon: Icons.open_in_new_rounded,
                label: 'Open Preview',
                onTap: () => onOpen(target),
              ),
              _InspectorActionTile(
                icon: AppIcons.rename,
                label: 'Rename',
                onTap: () => onRename(target),
              ),
              _InspectorActionTile(
                icon: AppIcons.move,
                label: 'Move',
                onTap: () => onMove(target),
              ),
              _InspectorActionTile(
                icon: AppIcons.copy,
                label: 'Copy',
                onTap: () => onCopy(target),
              ),
              const SizedBox(height: 4),
              _InspectorActionTile(
                icon: AppIcons.delete,
                label: 'Delete',
                isDestructive: true,
                onTap: () => onDelete(target),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Renders compact 2-column metadata summary grid.
  Widget _buildMetaGrid(
    AppColorsExtension colors,
    FileRecord target,
    String ext,
    String dateStr,
  ) {
    Widget cell(String label, String value) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textTertiary,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: cell('Size', target.formattedSize)),
            const SizedBox(width: 12),
            Expanded(child: cell('Type', ext)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: cell('Uploaded', dateStr)),
            const SizedBox(width: 12),
            Expanded(child: cell('Chunks', '${target.chunkCount}')),
          ],
        ),
      ],
    );
  }
}

/// Interactive row action item inside [BrowserInspectorPane].
class _InspectorActionTile extends StatelessWidget {
  /// Leading icon.
  final IconData icon;

  /// Action title.
  final String label;

  /// Highlights action in destructive error color.
  final bool isDestructive;

  /// Tap callback.
  final VoidCallback onTap;

  /// Constructs _InspectorActionTile.
  const _InspectorActionTile({
    required this.icon,
    required this.label,
    this.isDestructive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final fg = isDestructive ? colors.error : colors.textPrimary;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Icon(icon, color: fg, size: 18),
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
