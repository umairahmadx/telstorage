/*
 * File: settings_screen.dart
 * Description: Adaptive Settings control center providing profile info, storage usage, cache, backup, appearance, and desktop master-detail layout.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/routing/app_router.dart';
import 'package:telstorage/core/services/auth_service.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/home/presentation/screens/home/viewmodel/home_view_model.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_page_header.dart';
import 'package:telstorage/shared/widgets/app_surface_card.dart';
import 'package:telstorage/shared/widgets/mobile_shell.dart';
import 'widgets/settings_appearance_card.dart';
import 'widgets/settings_backup_card.dart';
import 'widgets/settings_cache_card.dart';
import 'widgets/settings_desktop_nav.dart';
import 'widgets/settings_profile_card.dart';
import 'widgets/settings_storage_card.dart';
import 'widgets/settings_tools_card.dart';

/// Screen component rendering app settings and control center.
class SettingsScreen extends StatefulWidget {
  /// Constructs SettingsScreen.
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// State controller for SettingsScreen.
class _SettingsScreenState extends State<SettingsScreen> {
  /// Selected section in the desktop master-detail layout.
  SettingsSectionId _selectedSection = SettingsSectionId.all;

  /// Prompts confirmation dialog and performs logout.
  Future<void> _confirmSignOut(AppColorsExtension colors) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.bgSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Sign Out',
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to sign out? Your offline cache will remain safe.',
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: colors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.error,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text('Sign Out', style: TextStyle(color: colors.bgPrimary)),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      await AuthService.instance.logout();
      if (mounted) {
        Navigator.of(context, rootNavigator: true)
            .pushNamedAndRemoveUntil(AppRouter.login, (route) => false);
      }
    }
  }

  /// Returns the ordered list of section widgets filtered by [section].
  List<Widget> _buildSections(
    AppColorsExtension colors,
    HomeState state,
    SettingsSectionId section, {
    required bool includeSignOut,
  }) {
    bool show(SettingsSectionId id) =>
        section == SettingsSectionId.all || section == id;

    return [
      if (section == SettingsSectionId.all) ...[
        SettingsProfileCard(state: state),
        const SizedBox(height: 24),
      ],
      if (show(SettingsSectionId.storage)) ...[
        _sectionLabel(colors, 'STORAGE'),
        const SizedBox(height: 8),
        SettingsStorageCard(state: state),
        const SizedBox(height: 24),
      ],
      if (show(SettingsSectionId.cache)) ...[
        _sectionLabel(colors, 'CACHE & DATA'),
        const SizedBox(height: 8),
        const SettingsCacheCard(),
        const SizedBox(height: 24),
      ],
      if (show(SettingsSectionId.backup)) ...[
        _sectionLabel(colors, 'AUTO BACKUP'),
        const SizedBox(height: 8),
        const SettingsBackupCard(),
        const SizedBox(height: 24),
      ],
      if (show(SettingsSectionId.tools)) ...[
        _sectionLabel(colors, 'TOOLS & ABOUT'),
        const SizedBox(height: 8),
        const SettingsToolsCard(),
        const SizedBox(height: 24),
      ],
      if (show(SettingsSectionId.appearance)) ...[
        _sectionLabel(colors, 'APPEARANCE'),
        const SizedBox(height: 8),
        const SettingsAppearanceCard(),
        const SizedBox(height: 32),
      ],
      if (includeSignOut) _buildSignOutButton(colors),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final isDesktopChrome = context.isDesktopChrome;
    final isExpanded = context.isExpandedLayout;

    return Scaffold(
      backgroundColor: colors.bgPrimary,
      body: BlocBuilder<HomeCubit, HomeState>(
        builder: (context, state) {
          if (isDesktopChrome) {
            return Column(
              children: [
                const DesktopPageHeader(
                  title: 'Settings',
                  subtitle:
                      'Manage account, storage, cache, backup, and appearance',
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: AppBreakpoints.maxContentWidth,
                        ),
                        child: isExpanded
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 240,
                                    child: SettingsDesktopNav(
                                      state: state,
                                      selectedSection: _selectedSection,
                                      onSectionSelected: (id) => setState(
                                        () => _selectedSection = id,
                                      ),
                                      onSignOut: () => _confirmSignOut(colors),
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  Expanded(
                                    child: ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 760),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: _buildSections(
                                          colors,
                                          state,
                                          _selectedSection,
                                          includeSignOut: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 760),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: _buildSections(
                                    colors,
                                    state,
                                    SettingsSectionId.all,
                                    includeSignOut: true,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          return CustomScrollView(
            slivers: [
              SliverAppBar(
                backgroundColor: colors.bgPrimary,
                elevation: 0,
                pinned: true,
                leading: IconButton(
                  icon: const Icon(Icons.menu_rounded),
                  onPressed: () => MobileShell.of(context)?.openDrawer(),
                ),
                title: const Text('Settings'),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(
                    _buildSections(
                      colors,
                      state,
                      SettingsSectionId.all,
                      includeSignOut: true,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Renders uppercase section label header.
  Widget _sectionLabel(AppColorsExtension colors, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          color: colors.textTertiary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  /// Builds sign out button card.
  Widget _buildSignOutButton(AppColorsExtension colors) {
    return AppSurfaceCard(
      color: colors.bgSurface,
      radius: 16,
      borderColor: colors.borderSubtle,
      onTap: () => _confirmSignOut(colors),
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.logout_rounded, color: colors.error, size: 20),
          const SizedBox(width: 8),
          Text(
            'Sign Out',
            style: TextStyle(
              color: colors.error,
              fontWeight: FontWeight.w600,
              fontSize: 15,
            ),
          ),
        ],
      ),
    );
  }
}
