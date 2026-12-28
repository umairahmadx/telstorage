/*
 * File: settings_desktop_nav.dart
 * Description: Inner master-detail category navigation panel for desktop SettingsScreen.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/home/presentation/screens/home/viewmodel/home_view_model.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';
import 'package:telstorage/shared/widgets/user/app_user_avatar.dart';

/// Category identifiers displayed inside desktop SettingsScreen.
enum SettingsSectionId {
  /// Overview & profile header.
  all,

  /// Storage usage breakdown.
  storage,

  /// Local cache & data management.
  cache,

  /// Auto-backup configuration.
  backup,

  /// Diagnostics, error logs, and about screen.
  tools,

  /// Theme and appearance settings.
  appearance,
}

/// Left category menu column used in the desktop master-detail Settings layout.
class SettingsDesktopNav extends StatelessWidget {
  /// Current HomeState providing user profile details.
  final HomeState state;

  /// Currently selected settings section.
  final SettingsSectionId selectedSection;

  /// Callback invoked when user selects a section.
  final ValueChanged<SettingsSectionId> onSectionSelected;

  /// Callback invoked when user taps Sign Out.
  final VoidCallback onSignOut;

  /// Constructs SettingsDesktopNav.
  const SettingsDesktopNav({
    super.key,
    required this.state,
    required this.selectedSection,
    required this.onSectionSelected,
    required this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final name = state.userName ?? 'User';
    final email = state.userEmail ?? 'Connected to Telegram';

    return AppSurfaceCard(
      padding: const EdgeInsets.all(12),
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            child: Row(
              children: [
                AppUserAvatar(name: name, size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        email,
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
              ],
            ),
          ),
          Divider(color: colors.borderSubtle),
          const SizedBox(height: 8),
          _NavRow(
            icon: Icons.grid_view_rounded,
            label: 'All Settings',
            isSelected: selectedSection == SettingsSectionId.all,
            onTap: () => onSectionSelected(SettingsSectionId.all),
          ),
          _NavRow(
            icon: Icons.pie_chart_outline_rounded,
            label: 'Storage Usage',
            isSelected: selectedSection == SettingsSectionId.storage,
            onTap: () => onSectionSelected(SettingsSectionId.storage),
          ),
          _NavRow(
            icon: Icons.storage_rounded,
            label: 'Cache & Data',
            isSelected: selectedSection == SettingsSectionId.cache,
            onTap: () => onSectionSelected(SettingsSectionId.cache),
          ),
          _NavRow(
            icon: Icons.backup_outlined,
            label: 'Auto Backup',
            isSelected: selectedSection == SettingsSectionId.backup,
            onTap: () => onSectionSelected(SettingsSectionId.backup),
          ),
          _NavRow(
            icon: Icons.palette_outlined,
            label: 'Appearance',
            isSelected: selectedSection == SettingsSectionId.appearance,
            onTap: () => onSectionSelected(SettingsSectionId.appearance),
          ),
          _NavRow(
            icon: Icons.build_outlined,
            label: 'Tools & About',
            isSelected: selectedSection == SettingsSectionId.tools,
            onTap: () => onSectionSelected(SettingsSectionId.tools),
          ),
          const SizedBox(height: 8),
          Divider(color: colors.borderSubtle),
          const SizedBox(height: 8),
          _NavRow(
            icon: Icons.logout_rounded,
            label: 'Sign Out',
            isSelected: false,
            isDestructive: true,
            onTap: onSignOut,
          ),
        ],
      ),
    );
  }
}

/// Interactive row inside [SettingsDesktopNav].
class _NavRow extends StatelessWidget {
  /// Leading icon.
  final IconData icon;

  /// Row title.
  final String label;

  /// Whether this row is active.
  final bool isSelected;

  /// Highlights row with error token for Sign Out.
  final bool isDestructive;

  /// Tap callback.
  final VoidCallback onTap;

  /// Constructs _NavRow.
  const _NavRow({
    required this.icon,
    required this.label,
    required this.isSelected,
    this.isDestructive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final radius = BorderRadius.circular(10);
    final fg = isDestructive
        ? colors.error
        : (isSelected ? colors.textPrimary : colors.textSecondary);
    final bg = isSelected ? colors.bgSurfaceInset : Colors.transparent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: bg,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(icon, color: fg, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: fg,
                      fontSize: 13,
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
    );
  }
}
