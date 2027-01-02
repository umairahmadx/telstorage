/*
 * File: recent_files_section.dart
 * Description: Section component rendering recently accessed/uploaded files as a desktop table on expanded+ widths and AppFileTile list on compact/medium.
 */

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/navigation/navigation_intent.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_data_table_header.dart';
import 'package:telstorage/shared/widgets/thumbnail_widget.dart';
import 'package:telstorage/shared/widgets/tiles/app_file_tile.dart';
import 'package:telstorage/shared/widgets/typography/app_section_label.dart';

/// Section widget rendering recent file items adaptively as cards or a desktop table.
class RecentFilesSection extends StatelessWidget {
  /// List of recent FileRecords.
  final List<FileRecord> files;

  /// Callback when user taps more options button on a file.
  final ValueChanged<FileRecord> onMore;

  /// Callback when user taps a file tile directly. Defaults to onMore if null.
  final ValueChanged<FileRecord>? onFileTap;

  /// Constructs RecentFilesSection.
  const RecentFilesSection({
    super.key,
    required this.files,
    required this.onMore,
    this.onFileTap,
  });

  /// Maps a file MIME type to a concise category badge label.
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

  /// Resolves an accent hue matching TelStorage category tokens.
  Color _categoryColor(AppColorsExtension colors, FileRecord file) {
    final mime = file.mimeType.toLowerCase();
    if (mime.startsWith('image/')) return colors.filePalette;
    if (mime.startsWith('video/')) return colors.fileVideo;
    if (mime.contains('pdf')) return colors.filePdf;
    if (mime.contains('zip') || mime.contains('tar') || mime.contains('rar')) {
      return colors.fileZip;
    }
    return colors.brandPrimary;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final useTable = context.isExpandedLayout;

    return Column(
      children: [
        AppSectionLabel(
          label: 'Recent Files',
          actionText: 'View all',
          padding: const EdgeInsets.only(bottom: 12),
          onActionTap: () => ServiceLocator.instance.navigation
              .navigateTo(AppDestination.files),
        ),
        if (files.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(40.0),
              child: Text(
                'No recent files',
                style: TextStyle(color: colors.textTertiary),
              ),
            ),
          )
        else if (useTable)
          _buildDesktopTable(colors)
        else
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: files.length,
            itemBuilder: (context, i) {
              final file = files[i];
              return AppFileTile(
                key: ValueKey(file.fileId),
                file: file,
                heroPrefix: 'recent',
                onTap: () => (onFileTap ?? onMore)(file),
                onActionTap: () => onMore(file),
              );
            },
          ),
      ],
    );
  }

  /// Renders recent files as a multi-column desktop table card.
  Widget _buildDesktopTable(AppColorsExtension colors) {
    return Material(
      color: colors.bgSurface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.borderSubtle),
      ),
      child: Column(
        children: [
          const DesktopDataTableHeader(
            columns: [
              DesktopTableColumn(label: 'Name', flex: 5),
              DesktopTableColumn(label: 'Category', flex: 2),
              DesktopTableColumn(label: 'Size', flex: 2),
              DesktopTableColumn(label: 'Modified', flex: 2),
              DesktopTableColumn(
                label: 'Actions',
                width: 64,
                textAlign: TextAlign.right,
              ),
            ],
          ),
          ...files.asMap().entries.map((entry) {
            final isLast = entry.key == files.length - 1;
            final file = entry.value;
            final catColor = _categoryColor(colors, file);
            final dateStr = DateFormat('dd MMM yyyy').format(file.uploadedAt);

            return Material(
              key: ValueKey(file.fileId),
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () => (onFileTap ?? onMore)(file),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    border: isLast
                        ? null
                        : Border(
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
                              child: ThumbnailWidget(
                                file: file,
                                width: 34,
                                height: 34,
                              ),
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
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: catColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _categoryLabel(file),
                              style: TextStyle(
                                color: catColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          file.formattedSize,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          dateStr,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            tooltip: 'File actions',
                            icon: Icon(
                              AppIcons.moreVert,
                              color: colors.textSecondary,
                              size: 18,
                            ),
                            onPressed: () => onMore(file),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
