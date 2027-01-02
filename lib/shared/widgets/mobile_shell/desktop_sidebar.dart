/*
 * File: desktop_sidebar.dart
 * Description: Collapsible desktop sidebar providing primary navigation, nested transfer shortcuts, category filters, and storage status.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/navigation/navigation_intent.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'desktop_sidebar_items.dart';

/// Adaptive collapsible desktop sidebar shown on medium and wider viewports.
class DesktopSidebar extends StatelessWidget {
  /// Active shell destination index (0 home, 1 files, 3 transfer, 4 settings).
  final int currentIndex;

  /// Active transfer sub-tab index (0 downloads, 1 uploads, 2 shared links).
  final int activeTransferTab;

  /// Active browser category filter, if any.
  final String? activeCategory;

  /// Whether the sidebar renders expanded (240px) or collapsed (72px).
  final bool isExpanded;

  /// Total cloud storage used in megabytes for the compact status card.
  final double storageUsedMb;

  /// Callback invoked when a shell tab index is selected.
  final ValueChanged<int> onTabSelected;

  /// Callback invoked when a specific transfer destination is selected.
  final ValueChanged<AppDestination> onDestinationSelected;

  /// Callback invoked when a quick category filter is selected.
  final ValueChanged<String> onCategorySelected;

  /// Callback invoked to toggle expanded/collapsed sidebar state.
  final VoidCallback onToggleExpanded;

  /// Constructs DesktopSidebar.
  const DesktopSidebar({
    super.key,
    required this.currentIndex,
    required this.activeTransferTab,
    this.activeCategory,
    required this.isExpanded,
    this.storageUsedMb = 0,
    required this.onTabSelected,
    required this.onDestinationSelected,
    required this.onCategorySelected,
    required this.onToggleExpanded,
  });

  /// Formats megabyte readout into MB or GB string.
  String get _storageLabel {
    if (storageUsedMb >= 1024) {
      return '${(storageUsedMb / 1024).toStringAsFixed(1)} GB';
    }
    return '${storageUsedMb.toStringAsFixed(0)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final width = isExpanded ? 240.0 : 72.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      width: width,
      color: colors.bgPrimary,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildBrandHeader(colors),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isExpanded ? 14 : 12,
                vertical: 6,
              ),
              child: _buildUploadButton(colors),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.symmetric(horizontal: isExpanded ? 10 : 12),
                children: [
                  DesktopSidebarNavItem(
                    icon: AppIcons.navHomeOutlined,
                    activeIcon: AppIcons.navHome,
                    label: 'Home',
                    isSelected: currentIndex == 0,
                    isExpanded: isExpanded,
                    onTap: () => onTabSelected(0),
                  ),
                  DesktopSidebarNavItem(
                    icon: AppIcons.navFiles,
                    activeIcon: AppIcons.navFiles,
                    label: 'Files',
                    isSelected: currentIndex == 1 && activeCategory == null,
                    isExpanded: isExpanded,
                    onTap: () => onDestinationSelected(AppDestination.files),
                  ),
                  DesktopSidebarNavItem(
                    icon: AppIcons.navTransfer,
                    activeIcon: AppIcons.navTransfer,
                    label: 'Transfers',
                    isSelected: currentIndex == 3,
                    isExpanded: isExpanded,
                    onTap: () => onTabSelected(3),
                  ),
                  if (isExpanded && currentIndex == 3) ...[
                    DesktopSidebarSubItem(
                      icon: AppIcons.navDownloads,
                      label: 'Downloads',
                      isSelected: activeTransferTab == 0,
                      onTap: () => onDestinationSelected(
                        AppDestination.transferDownloads,
                      ),
                    ),
                    DesktopSidebarSubItem(
                      icon: AppIcons.navUploads,
                      label: 'Uploads',
                      isSelected: activeTransferTab == 1,
                      onTap: () => onDestinationSelected(
                        AppDestination.transferUploads,
                      ),
                    ),
                    DesktopSidebarSubItem(
                      icon: AppIcons.navShared,
                      label: 'Shared Links',
                      isSelected: activeTransferTab == 2,
                      onTap: () => onDestinationSelected(
                        AppDestination.transferShared,
                      ),
                    ),
                  ],
                  DesktopSidebarNavItem(
                    icon: AppIcons.navSettings,
                    activeIcon: AppIcons.navSettings,
                    label: 'Settings',
                    isSelected: currentIndex == 4,
                    isExpanded: isExpanded,
                    onTap: () => onTabSelected(4),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 12,
                    ),
                    child: Divider(color: colors.borderSubtle),
                  ),
                  if (isExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                      child: Text(
                        'CATEGORIES',
                        style: TextStyle(
                          color: colors.textTertiary,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                  DesktopSidebarNavItem(
                    icon: Icons.photo_library_outlined,
                    activeIcon: Icons.photo_library_rounded,
                    label: 'Images',
                    isSelected: currentIndex == 1 &&
                        activeCategory == AppConstants.categoryImages,
                    isExpanded: isExpanded,
                    onTap: () =>
                        onCategorySelected(AppConstants.categoryImages),
                  ),
                  DesktopSidebarNavItem(
                    icon: Icons.movie_outlined,
                    activeIcon: Icons.movie_rounded,
                    label: 'Videos',
                    isSelected: currentIndex == 1 &&
                        activeCategory == AppConstants.categoryVideos,
                    isExpanded: isExpanded,
                    onTap: () =>
                        onCategorySelected(AppConstants.categoryVideos),
                  ),
                  DesktopSidebarNavItem(
                    icon: Icons.description_outlined,
                    activeIcon: Icons.description_rounded,
                    label: 'Documents',
                    isSelected: currentIndex == 1 &&
                        activeCategory == AppConstants.categoryDocuments,
                    isExpanded: isExpanded,
                    onTap: () =>
                        onCategorySelected(AppConstants.categoryDocuments),
                  ),
                  DesktopSidebarNavItem(
                    icon: Icons.audio_file_outlined,
                    activeIcon: Icons.audio_file_rounded,
                    label: 'Audio',
                    isSelected: currentIndex == 1 &&
                        activeCategory == AppConstants.categoryAudio,
                    isExpanded: isExpanded,
                    onTap: () => onCategorySelected(AppConstants.categoryAudio),
                  ),
                  DesktopSidebarNavItem(
                    icon: Icons.folder_zip_outlined,
                    activeIcon: Icons.folder_zip_rounded,
                    label: 'Archives',
                    isSelected: currentIndex == 1 &&
                        activeCategory == AppConstants.categoryArchives,
                    isExpanded: isExpanded,
                    onTap: () =>
                        onCategorySelected(AppConstants.categoryArchives),
                  ),
                ],
              ),
            ),
            _buildFooter(colors),
          ],
        ),
      ),
    );
  }

  /// Builds top logo and wordmark row.
  Widget _buildBrandHeader(AppColorsExtension colors) {
    return SizedBox(
      height: 68,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisAlignment:
              isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.brandPrimary,
                borderRadius: BorderRadius.circular(10),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/images/logo.png',
                fit: BoxFit.cover,
                errorBuilder: (ctx, err, stack) => const Icon(
                  AppIcons.cloudQueue,
                  color: AppColors.white,
                  size: 20,
                ),
              ),
            ),
            if (isExpanded) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'TelStorage',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Builds the primary upload / create action button.
  Widget _buildUploadButton(AppColorsExtension colors) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: colors.accentPrimary,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: radius,
        onTap: () => onTabSelected(2),
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(AppIcons.add, color: colors.bgPrimary, size: 20),
              if (isExpanded) ...[
                const SizedBox(width: 8),
                Text(
                  'New / Upload',
                  style: TextStyle(
                    color: colors.bgPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Builds bottom compact storage readout and sidebar collapse toggle.
  Widget _buildFooter(AppColorsExtension colors) {
    return Padding(
      padding: EdgeInsets.all(isExpanded ? 12 : 10),
      child: isExpanded
          ? Material(
              color: colors.bgSurface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colors.borderSubtle),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$_storageLabel used',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'Unlimited cloud',
                            style: TextStyle(
                              color: colors.textTertiary,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Collapse sidebar',
                      icon: Icon(
                        Icons.view_sidebar_outlined,
                        color: colors.textSecondary,
                        size: 18,
                      ),
                      onPressed: onToggleExpanded,
                    ),
                  ],
                ),
              ),
            )
          : Center(
              child: IconButton(
                tooltip: 'Expand sidebar',
                icon: Icon(
                  Icons.view_sidebar_outlined,
                  color: colors.textSecondary,
                  size: 20,
                ),
                onPressed: onToggleExpanded,
              ),
            ),
    );
  }
}
