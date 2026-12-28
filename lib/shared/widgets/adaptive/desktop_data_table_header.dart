/*
 * File: desktop_data_table_header.dart
 * Description: Reusable column header row for desktop multi-column file and transfer tables.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';

/// Column descriptor for [DesktopDataTableHeader].
class DesktopTableColumn {
  /// Column title text (rendered uppercase).
  final String label;

  /// Flex weight for flexible columns.
  final int flex;

  /// Optional fixed column width (overrides [flex] when provided).
  final double? width;

  /// Horizontal text alignment.
  final TextAlign textAlign;

  /// Optional callback invoked when the header column is tapped for sorting.
  final VoidCallback? onTap;

  /// Optional sort arrow direction (true = ascending, false = descending).
  final bool? sortAscending;

  /// Constructs DesktopTableColumn.
  const DesktopTableColumn({
    required this.label,
    this.flex = 1,
    this.width,
    this.textAlign = TextAlign.left,
    this.onTap,
    this.sortAscending,
  });
}

/// Subtle header bar displayed above desktop tabular rows.
class DesktopDataTableHeader extends StatelessWidget {
  /// Ordered column definitions.
  final List<DesktopTableColumn> columns;

  /// Padding around the header strip.
  final EdgeInsetsGeometry padding;

  /// Constructs DesktopDataTableHeader.
  const DesktopDataTableHeader({
    super.key,
    required this.columns,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle),
        ),
      ),
      child: Row(
        children: columns.map((col) {
          final labelChild = Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: col.textAlign == TextAlign.right
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  col.label.toUpperCase(),
                  textAlign: col.textAlign,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
              if (col.sortAscending != null) ...[
                const SizedBox(width: 4),
                Icon(
                  col.sortAscending!
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 13,
                  color: colors.textSecondary,
                ),
              ],
            ],
          );

          final cell = col.onTap != null
              ? Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: col.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      child: labelChild,
                    ),
                  ),
                )
              : labelChild;

          if (col.width != null) {
            return SizedBox(
              width: col.width,
              child: Align(
                alignment: col.textAlign == TextAlign.right
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: cell,
              ),
            );
          }

          return Expanded(flex: col.flex, child: cell);
        }).toList(),
      ),
    );
  }
}
