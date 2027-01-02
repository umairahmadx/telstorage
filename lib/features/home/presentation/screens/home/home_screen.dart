/*
 * File: home_screen.dart
 * Description: Adaptive Home dashboard displaying greeting, storage statistics, quick actions, and recent files.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/navigation/navigation_intent.dart';
import 'package:telstorage/core/services/document_viewer_cache_service.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/audio_player/audio_player_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/document_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/image_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/video_player_screen.dart';
import 'package:telstorage/shared/widgets/adaptive/adaptive_modal.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';
import 'package:telstorage/shared/widgets/adaptive/desktop_page_header.dart';
import 'package:telstorage/shared/widgets/dialogs/app_dialogs.dart';
import 'package:telstorage/shared/widgets/mobile_shell.dart';
import 'package:telstorage/shared/widgets/share_link_sheet.dart';
import 'package:telstorage/shared/widgets/user/app_user_avatar.dart';
import 'viewmodel/home_view_model.dart';
import 'widgets/home_desktop_quick_actions.dart';
import 'widgets/home_greeting_card.dart';
import 'widgets/recent_files_section.dart';
import 'widgets/storage_overview_card.dart';

/// Screen component rendering the main dashboard.
class HomeScreen extends StatefulWidget {
  /// Constructs the HomeScreen.
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// State controller for HomeScreen initializing dashboard data.
class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    context.read<HomeCubit>().initialize();
  }

  /// Displays file detail actions modal adaptively.
  void _showFileDetail(FileRecord file) {
    AppDialogs.showFileDetail(
      context,
      file: file,
      onShare: () {
        Navigator.pop(context);
        _showShareSheet(file);
      },
      onDownload: () {
        Navigator.pop(context);
        _downloadFile(file);
      },
      onRename: () async {
        Navigator.pop(context);
        final newName = await AppDialogs.showRenameFile(
          context,
          fileName: file.name,
        );
        if (newName != null && newName.trim().isNotEmpty && mounted) {
          context.read<HomeCubit>().renameFile(file.fileId, newName.trim());
        }
      },
      onDelete: () async {
        Navigator.pop(context);
        final confirm = await AppDialogs.showConfirm(
          context,
          title: 'Delete File',
          message:
              'Are you sure you want to delete "${file.name}"? This action cannot be undone.',
          confirmText: 'Delete',
          isDestructive: true,
        );
        if (confirm == true && mounted) {
          context.read<HomeCubit>().deleteFile(file.fileId);
        }
      },
    );
  }

  /// Opens the appropriate viewer or detail modal for a recent file.
  void _handleFileTap(FileRecord file, List<FileRecord> recentFiles) {
    if (ImageViewerCacheService.isImageRecord(file)) {
      final images =
          recentFiles.where(ImageViewerCacheService.isImageRecord).toList();
      final initialIndex =
          images.indexWhere((img) => img.fileId == file.fileId);
      ImageViewerScreen.open(
        context,
        images: images,
        initialIndex: initialIndex >= 0 ? initialIndex : 0,
        heroPrefix: 'recent',
      );
    } else if (VideoPlayerScreen.isVideoRecord(file)) {
      final videos =
          recentFiles.where(VideoPlayerScreen.isVideoRecord).toList();
      final initialIndex =
          videos.indexWhere((vid) => vid.fileId == file.fileId);
      VideoPlayerScreen.open(
        context,
        videos: videos,
        initialIndex: initialIndex >= 0 ? initialIndex : 0,
        heroPrefix: 'recent',
      );
    } else if (AudioPlayerScreen.isAudioRecord(file)) {
      final tracks =
          recentFiles.where(AudioPlayerScreen.isAudioRecord).toList();
      final initialIndex = tracks.indexWhere((t) => t.fileId == file.fileId);
      AudioPlayerScreen.open(
        context,
        tracks: tracks,
        initialIndex: initialIndex >= 0 ? initialIndex : 0,
        heroPrefix: 'recent',
      );
    } else if (DocumentViewerCacheService.isDocumentRecord(file)) {
      DocumentViewerScreen.open(context, file: file);
    } else {
      _showFileDetail(file);
    }
  }

  /// Displays web share link configuration modal adaptively.
  void _showShareSheet(FileRecord file) {
    final existing = context.read<HomeCubit>().getShareJob(file.fileId);

    showAdaptiveModal(
      context: context,
      builder: (ctx) => ShareLinkSheet(
        file: file,
        shareUrl: existing?.shareUrl,
        onGenerateLink: (pwd, expiry, vanitySlug, maxDownloads) {
          context.read<HomeCubit>().shareFile(
                file,
                password: pwd,
                expiryDays: expiry,
                vanitySlug: vanitySlug,
                maxDownloads: maxDownloads,
              );
        },
      ),
    );
  }

  /// Triggers file download through ViewModel with conflict check.
  Future<void> _downloadFile(FileRecord file) async {
    HapticFeedback.mediumImpact();
    var policy = DownloadConflictPolicy.overwrite;
    if (!kIsWeb) {
      final hasConflict =
          await ServiceLocator.instance.downloadQueue.checkFileConflict(file);
      if (hasConflict && mounted) {
        final decision = await AppDialogs.showFileConflictDialog(
          context,
          fileName: file.name,
        );
        if (decision == null) return;
        if (decision.policy == DownloadConflictPolicy.skip) return;
        policy = decision.policy;
      }
    }

    if (!mounted) return;
    final cubit = context.read<HomeCubit>();
    await cubit.downloadFile(file, policy: policy);
    if (mounted) {
      final error = cubit.state.errorMessage;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error ?? 'Downloading ${file.name}…'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: error == null ? 2 : 4),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    final isDesktopChrome = context.isDesktopChrome;
    final isExpanded = context.isExpandedLayout;

    return BlocBuilder<HomeCubit, HomeState>(
      builder: (context, state) {
        return Scaffold(
          appBar: isDesktopChrome
              ? null
              : AppBar(
                  leading: IconButton(
                    icon: const Icon(Icons.menu_rounded),
                    onPressed: () => MobileShell.of(context)?.openDrawer(),
                  ),
                  title: const Text('Home'),
                  actions: [
                    if (state.isSyncing)
                      Padding(
                        padding: const EdgeInsets.only(right: 16),
                        child: Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              value: state.syncProgress > 0
                                  ? state.syncProgress
                                  : null,
                              color: colors.accentPrimary,
                            ),
                          ),
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.download_rounded),
                      onPressed: () => ServiceLocator.instance.navigation
                          .navigateTo(AppDestination.transferDownloads),
                    ),
                  ],
                ),
          body: Column(
            children: [
              if (isDesktopChrome)
                DesktopPageHeader(
                  title: 'Home',
                  actions: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.bgSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: colors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: state.isSyncing
                                  ? colors.brandPrimary
                                  : colors.success,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            state.isSyncing ? 'Syncing…' : 'Synced',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Sync now',
                      icon: Icon(
                        Icons.refresh_rounded,
                        color: colors.textPrimary,
                      ),
                      onPressed: state.isSyncing
                          ? null
                          : () => context
                              .read<HomeCubit>()
                              .sync(userInitiated: true),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Downloads',
                      icon: Icon(
                        Icons.download_rounded,
                        color: colors.textPrimary,
                      ),
                      onPressed: () => ServiceLocator.instance.navigation
                          .navigateTo(AppDestination.transferDownloads),
                    ),
                    const SizedBox(width: 8),
                    AppUserAvatar(
                      name: state.userName ?? 'User',
                      size: 32,
                    ),
                  ],
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () =>
                      context.read<HomeCubit>().sync(userInitiated: true),
                  color: colors.accentPrimary,
                  backgroundColor: colors.bgSurface,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktopChrome ? 28 : 20,
                    ),
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: AppBreakpoints.maxContentWidth,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 20),
                            if (isExpanded)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: Column(
                                      children: [
                                        HomeGreetingCard(state: state),
                                        const SizedBox(height: 16),
                                        StorageOverviewCard(state: state),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 20),
                                  Expanded(
                                    flex: 2,
                                    child: HomeDesktopQuickActions(
                                      state: state,
                                      onNavigate: (destination) =>
                                          ServiceLocator.instance.navigation
                                              .navigateTo(destination),
                                    ),
                                  ),
                                ],
                              )
                            else ...[
                              HomeGreetingCard(state: state),
                              const SizedBox(height: 24),
                              StorageOverviewCard(state: state),
                            ],
                            const SizedBox(height: 32),
                            RecentFilesSection(
                              files: state.recentFiles,
                              onMore: _showFileDetail,
                              onFileTap: (f) =>
                                  _handleFileTap(f, state.recentFiles),
                            ),
                            const SizedBox(height: 40),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
