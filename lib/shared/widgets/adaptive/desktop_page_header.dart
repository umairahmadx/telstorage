/*
 * File: desktop_page_header.dart
 * Description: Slim unified desktop header bar replacing mobile AppBar chrome on medium and wider viewports.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';

/// Top header bar used across primary desktop screens (Home, Files, Transfers, Settings).
class DesktopPageHeader extends StatelessWidget {
  /// Primary title text displayed when [leading] is null.
  final String? title;

  /// Optional subtitle displayed beneath [title].
  final String? subtitle;

  /// Optional custom left widget (such as breadcrumb navigation).
  final Widget? leading;

  /// Optional center widget (such as inline search field or segmented tabs).
  final Widget? center;

  /// Right-aligned action controls.
  final List<Widget> actions;

  /// Fixed header height.
  final double height;

  /// Horizontal content padding.
  final EdgeInsetsGeometry padding;

  /// Constructs DesktopPageHeader.
  const DesktopPageHeader({
    super.key,
    this.title,
    this.subtitle,
    this.leading,
    this.center,
    this.actions = const [],
    this.height = 68,
    this.padding = const EdgeInsets.symmetric(horizontal: 24),
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: colors.bgPrimary,
        border: Border(
          bottom: BorderSide(color: colors.borderSubtle),
        ),
      ),
      child: Row(
        children: [
          if (leading != null)
            Flexible(flex: 3, child: leading!)
          else if (title != null)
            Flexible(
              flex: 2,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title!,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          if (center != null) ...[
            const SizedBox(width: 20),
            Expanded(flex: 4, child: center!),
          ] else
            const Spacer(),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}
