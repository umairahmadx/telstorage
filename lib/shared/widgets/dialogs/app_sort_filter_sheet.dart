/*
 * File: app_sort_filter_sheet.dart
 * Description: Centralized modal bottom sheet allowing user to configure file sorting and folder grouping options.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_event.dart';

/// Centralized modal bottom sheet for configuring sort criteria and grouping rules.
class AppSortFilterSheet extends StatelessWidget {
  /// Currently active sort option.
  final BrowserSortOption currentSort;

  /// Whether sorting is in ascending order.
  final bool isAscending;

  /// Currently active grouping mode.
  final BrowserGroupOption currentGroup;

  /// Callback when a new sort option is selected.
  final ValueChanged<BrowserSortOption> onSortChanged;

  /// Callback when a new grouping option is selected.
  final ValueChanged<BrowserGroupOption> onGroupChanged;

  /// Constructs AppSortFilterSheet.
  const AppSortFilterSheet({
    super.key,
    required this.currentSort,
    required this.isAscending,
    required this.currentGroup,
    required this.onSortChanged,
    required this.onGroupChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return Container(
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Sort & Group',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'SORT BY',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title:
                      Text('Name', style: TextStyle(color: colors.textPrimary)),
                  trailing: currentSort == BrowserSortOption.name
                      ? Icon(
                          isAscending
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          color: colors.accentPrimary)
                      : null,
                  onTap: () {
                    onSortChanged(BrowserSortOption.name);
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title:
                      Text('Date', style: TextStyle(color: colors.textPrimary)),
                  trailing: currentSort == BrowserSortOption.date
                      ? Icon(
                          isAscending
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          color: colors.accentPrimary)
                      : null,
                  onTap: () {
                    onSortChanged(BrowserSortOption.date);
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title:
                      Text('Size', style: TextStyle(color: colors.textPrimary)),
                  trailing: currentSort == BrowserSortOption.size
                      ? Icon(
                          isAscending
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          color: colors.accentPrimary)
                      : null,
                  onTap: () {
                    onSortChanged(BrowserSortOption.size);
                    Navigator.pop(context);
                  },
                ),
                Divider(color: colors.borderSubtle),
                Text(
                  'GROUP BY',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title: Text('Folders First',
                      style: TextStyle(color: colors.textPrimary)),
                  trailing: currentGroup == BrowserGroupOption.foldersFirst
                      ? Icon(Icons.check_rounded, color: colors.accentPrimary)
                      : null,
                  onTap: () {
                    onGroupChanged(BrowserGroupOption.foldersFirst);
                    Navigator.pop(context);
                  },
                ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title: Text('Mixed',
                      style: TextStyle(color: colors.textPrimary)),
                  trailing: currentGroup == BrowserGroupOption.mixed
                      ? Icon(Icons.check_rounded, color: colors.accentPrimary)
                      : null,
                  onTap: () {
                    onGroupChanged(BrowserGroupOption.mixed);
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
