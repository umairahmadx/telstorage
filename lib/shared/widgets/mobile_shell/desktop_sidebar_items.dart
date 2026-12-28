/*
 * File: desktop_sidebar_items.dart
 * Description: Navigation row widgets rendered inside DesktopSidebar.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';

/// Primary clickable navigation row inside [DesktopSidebar].
class DesktopSidebarNavItem extends StatelessWidget {
  /// Default icon when unselected.
  final IconData icon;

  /// Icon when selected.
  final IconData activeIcon;

  /// Destination label.
  final String label;

  /// Whether this destination is currently active.
  final bool isSelected;

  /// Whether label text should be rendered.
  final bool isExpanded;

  /// Tap callback.
  final VoidCallback onTap;

  /// Constructs DesktopSidebarNavItem.
  const DesktopSidebarNavItem({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isSelected,
    required this.isExpanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final radius = BorderRadius.circular(10);
    final bgColor = isSelected ? colors.bgSurfaceInset : Colors.transparent;
    final fgColor = isSelected ? colors.textPrimary : colors.textSecondary;

    final row = Material(
      color: bgColor,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isExpanded ? 12 : 0),
            child: Row(
              mainAxisAlignment: isExpanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Icon(isSelected ? activeIcon : icon, color: fgColor, size: 20),
                if (isExpanded) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: fgColor,
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: isExpanded ? row : Tooltip(message: label, child: row),
    );
  }
}

/// Indented secondary navigation row for Transfers sub-tabs.
class DesktopSidebarSubItem extends StatelessWidget {
  /// Icon for the sub-item.
  final IconData icon;

  /// Label for the sub-item.
  final String label;

  /// Whether this sub-tab is currently active.
  final bool isSelected;

  /// Tap callback.
  final VoidCallback onTap;

  /// Constructs DesktopSidebarSubItem.
  const DesktopSidebarSubItem({
    super.key,
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final radius = BorderRadius.circular(8);
    final fgColor = isSelected ? colors.brandPrimary : colors.textSecondary;

    return Padding(
      padding: const EdgeInsets.only(left: 22, bottom: 2),
      child: Material(
        color: isSelected
            ? colors.brandPrimary.withValues(alpha: 0.1)
            : Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(icon, color: fgColor, size: 16),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: fgColor,
                        fontSize: 12,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
