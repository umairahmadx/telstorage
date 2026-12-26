/*
 * File: desktop_nav_rail.dart
 * Description: Adaptive side navigation rail shown on wide desktop and web windows.
 */

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';

/// Side navigation rail mirroring the mobile bottom bar destinations on wide windows.
class DesktopNavRail extends StatelessWidget {
  /// Active shell destination index (0 home, 1 files, 3 transfer, 4 settings).
  final int currentIndex;

  /// Callback invoked with the shell destination index to switch to.
  final ValueChanged<int> onTabSelected;

  /// Constructs DesktopNavRail.
  const DesktopNavRail({
    super.key,
    required this.currentIndex,
    required this.onTabSelected,
  });

  int get _selectedRailIndex {
    switch (currentIndex) {
      case 0:
        return 0;
      case 1:
        return 1;
      case 3:
        return 2;
      default:
        return 3;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    const destinations = <int>[0, 1, 3, 4];

    return NavigationRail(
      selectedIndex: _selectedRailIndex,
      onDestinationSelected: (railIndex) =>
          onTabSelected(destinations[railIndex]),
      backgroundColor: colors.bgPrimary,
      labelType: NavigationRailLabelType.all,
      selectedIconTheme: IconThemeData(color: colors.accentPrimary, size: 24),
      unselectedIconTheme: IconThemeData(color: colors.textTertiary, size: 24),
      selectedLabelTextStyle: TextStyle(
        color: colors.accentPrimary,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(
        color: colors.textTertiary,
        fontSize: 11,
        fontWeight: FontWeight.w500,
      ),
      leading: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.accentPrimary,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              'assets/images/logo.png',
              fit: BoxFit.cover,
              errorBuilder: (ctx, err, stack) =>
                  Icon(AppIcons.cloudQueue, color: colors.bgPrimary, size: 24),
            ),
          ),
          const SizedBox(height: 16),
          FloatingActionButton(
            heroTag: 'desktop_add_action',
            mini: true,
            backgroundColor: colors.accentPrimary,
            foregroundColor: colors.bgPrimary,
            onPressed: () => onTabSelected(2),
            child: const Icon(AppIcons.add),
          ),
          const SizedBox(height: 8),
        ],
      ),
      destinations: const [
        NavigationRailDestination(
          icon: Icon(AppIcons.navHome),
          selectedIcon: Icon(AppIcons.navHome),
          label: Text('Home'),
        ),
        NavigationRailDestination(
          icon: Icon(AppIcons.navFiles),
          selectedIcon: Icon(AppIcons.navFiles),
          label: Text('Files'),
        ),
        NavigationRailDestination(
          icon: Icon(AppIcons.navTransfer),
          selectedIcon: Icon(AppIcons.navTransfer),
          label: Text('Transfer'),
        ),
        NavigationRailDestination(
          icon: Icon(AppIcons.more),
          selectedIcon: Icon(AppIcons.more),
          label: Text('More'),
        ),
      ],
    );
  }
}
