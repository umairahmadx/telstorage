/*
 * File: downloads_header.dart
 * Description: Adaptive header for Transfers displaying inline tabs/search on desktop and AppBar + segmented control on mobile.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_page_header.dart';
import 'package:telstorage/shared/widgets/app_search_field.dart';
import 'package:telstorage/shared/widgets/app_segmented_control.dart';
import 'package:telstorage/shared/widgets/mobile_shell.dart';

/// Preferred-size header containing navigation title, search, and segmented tab switch.
class DownloadsHeader extends StatelessWidget implements PreferredSizeWidget {
  /// Currently selected tab index.
  final int activeTab;

  /// Whether search field is displayed (mobile mode).
  final bool isSearching;

  /// Search input text controller.
  final TextEditingController searchCtrl;

  /// Callback when tab selection changes.
  final ValueChanged<int> onTabChanged;

  /// Callback to toggle search mode on mobile.
  final VoidCallback onToggleSearch;

  /// Callback on search query changes.
  final ValueChanged<String> onSearchQueryChanged;

  /// Callback to clear completed jobs.
  final VoidCallback onClearCompleted;

  /// Constructs DownloadsHeader.
  const DownloadsHeader({
    super.key,
    required this.activeTab,
    required this.isSearching,
    required this.searchCtrl,
    required this.onTabChanged,
    required this.onToggleSearch,
    required this.onSearchQueryChanged,
    required this.onClearCompleted,
  });

  @override
  Size get preferredSize => Size.fromHeight(isSearching ? 160 : 120);

  @override
  Widget build(BuildContext context) {
    if (context.isDesktopChrome) {
      final colors = Theme.of(context).extension<AppColorsExtension>()!;
      return DesktopPageHeader(
        title: 'Transfers',
        center: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: AppSegmentedControl<int>(
            segments: const [
              AppSegment(value: 0, label: 'Downloads'),
              AppSegment(value: 1, label: 'Uploads'),
              AppSegment(value: 2, label: 'Shared Links'),
            ],
            value: activeTab,
            onChanged: onTabChanged,
          ),
        ),
        actions: [
          SizedBox(
            width: 240,
            child: AppSearchField(
              hintText: 'Search transfers…',
              controller: searchCtrl,
              margin: EdgeInsets.zero,
              height: 40,
              onChanged: onSearchQueryChanged,
            ),
          ),
          if (activeTab == 0) ...[
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: onClearCompleted,
              icon: const Icon(Icons.delete_sweep_rounded, size: 18),
              label: const Text('Clear'),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.textPrimary,
                side: BorderSide(color: colors.borderSubtle),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBar(
          leading: IconButton(
            icon: const Icon(Icons.menu_rounded),
            onPressed: () => MobileShell.of(context)?.openDrawer(),
          ),
          title: const Text('Transfers'),
          actions: [
            IconButton(
              icon: Icon(
                isSearching ? Icons.close_rounded : Icons.search_rounded,
              ),
              onPressed: onToggleSearch,
            ),
            if (activeTab == 0)
              IconButton(
                icon: const Icon(Icons.delete_sweep_rounded),
                tooltip: 'Clear Completed',
                onPressed: onClearCompleted,
              ),
          ],
        ),
        if (isSearching)
          AppSearchField(
            hintText: 'Search downloads…',
            controller: searchCtrl,
            autofocus: true,
            onChanged: onSearchQueryChanged,
          )
        else
          AppSegmentedControl<int>(
            segments: const [
              AppSegment(value: 0, label: 'Downloads'),
              AppSegment(value: 1, label: 'Uploads'),
              AppSegment(value: 2, label: 'Shared Links'),
            ],
            value: activeTab,
            onChanged: onTabChanged,
          ),
      ],
    );
  }
}
