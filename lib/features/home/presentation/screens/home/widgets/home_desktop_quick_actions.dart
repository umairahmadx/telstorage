/*
 * File: home_desktop_quick_actions.dart
 * Description: Desktop quick-actions Bento card providing direct upload, folder creation, and transfer shortcuts.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/navigation/navigation_intent.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/platform_support.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';
import 'package:telstorage/shared/widgets/mobile_shell/mobile_shell_actions.dart';
import '../viewmodel/home_view_model.dart';

/// Quick actions Bento card displayed alongside storage overview on desktop HomeScreen.
class HomeDesktopQuickActions extends StatelessWidget {
  /// Current HomeState used for sync status display.
  final HomeState state;

  /// Constructs HomeDesktopQuickActions.
  const HomeDesktopQuickActions({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return AppSurfaceCard(
      padding: const EdgeInsets.all(20),
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Quick Actions',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _QuickActionTile(
                  icon: AppIcons.uploadFile,
                  label: 'Upload Files',
                  onTap: () => MobileShellActions.pickAndUploadFiles(
                    context,
                    currentIndex: 0,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PlatformSupport.supportsFolderUpload
                    ? _QuickActionTile(
                        icon: AppIcons.uploadFolder,
                        label: 'Upload Folder',
                        onTap: () => MobileShellActions.pickAndUploadFolder(
                          context,
                          currentIndex: 0,
                        ),
                      )
                    : _QuickActionTile(
                        icon: AppIcons.photoLibrary,
                        label: 'Media Gallery',
                        onTap: () => MobileShellActions.pickAndUploadMedia(
                          context,
                          currentIndex: 0,
                        ),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _QuickActionTile(
                  icon: AppIcons.navFiles,
                  label: 'Browse Files',
                  onTap: () => ServiceLocator.instance.navigation
                      .navigateTo(AppDestination.files),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _QuickActionTile(
                  icon: AppIcons.navTransfer,
                  label: 'Transfers',
                  onTap: () => ServiceLocator.instance.navigation
                      .navigateTo(AppDestination.transferDownloads),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.bgSurfaceInset,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  state.isSyncing
                      ? Icons.sync_rounded
                      : Icons.check_circle_outline_rounded,
                  size: 16,
                  color: state.isSyncing ? colors.brandPrimary : colors.success,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.isSyncing
                        ? (state.syncStatus.isEmpty
                            ? 'Syncing cloud index…'
                            : state.syncStatus)
                        : 'Cloud index up to date',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive rounded action button tile inside [HomeDesktopQuickActions].
class _QuickActionTile extends StatelessWidget {
  /// Leading icon.
  final IconData icon;

  /// Action label text.
  final String label;

  /// Tap callback.
  final VoidCallback onTap;

  /// Constructs _QuickActionTile.
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final radius = BorderRadius.circular(12);

    return Material(
      color: colors.bgSurfaceInset,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: colors.textPrimary, size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
