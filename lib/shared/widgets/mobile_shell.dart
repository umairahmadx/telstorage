/*
 * File: mobile_shell.dart
 * Description: Bottom navigation shell container hosting persistent tab views (Home, Files, Upload, Downloads, Settings).
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:file_share_intent/file_share_intent.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/app_logger.dart';

import '../../core/navigation/navigation_intent.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/service_locator.dart';
import '../../core/theme/app_theme.dart';
import '../../features/browser/presentation/screens/browser/browser_screen.dart';
import '../../features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import '../../features/downloads/presentation/screens/downloads/downloads_screen.dart';
import '../../features/home/presentation/screens/home/home_screen.dart';
import '../../features/settings/presentation/screens/settings/settings_screen.dart';
import '../../features/upload/presentation/viewmodels/incoming_share_destination_sheet.dart';
import '../../features/upload/presentation/viewmodels/incoming_share_service.dart';
import '../../features/upload/presentation/viewmodels/incoming_share_file_stub.dart'
    if (dart.library.io) '../../features/upload/presentation/viewmodels/incoming_share_file_native.dart';
import '../../features/upload/presentation/viewmodels/upload_file_picker_helper.dart';
import '../../features/upload/presentation/viewmodels/upload_view_model.dart';
import 'adaptive/app_breakpoints.dart';
import 'app_drawer.dart';
import 'mobile_shell/desktop_sidebar.dart';
import 'mobile_shell/mobile_bottom_nav.dart';
import 'mobile_shell/mobile_shell_notification_handler.dart';
import 'tab_visibility_scope.dart';

/// Shell component providing unified navigation scaffold with drawer and bottom bar.
class MobileShell extends StatefulWidget {
  /// Initial tab index to open.
  final int initialIndex;

  /// Constructs MobileShell.
  const MobileShell({super.key, this.initialIndex = 0});

  /// Accessor to find MobileShellState in context tree.
  static MobileShellState? of(BuildContext context) {
    return context.findAncestorStateOfType<MobileShellState>();
  }

  @override
  State<MobileShell> createState() => MobileShellState();
}

/// State controller for MobileShell managing active tab and deep-linked transfer notifications.
class MobileShellState extends State<MobileShell> {
  /// Currently active bottom tab index.
  late int _currentIndex;

  /// Scaffold key for opening navigation drawer.
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _handlingIncomingShare = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    ServiceLocator.instance.navigation.intentNotifier.addListener(
      _onIntentChanged,
    );
    NotificationService.instance.onNotificationTap = handleNotificationResponse;
    IncomingShareService.instance.addListener(_onIncomingShareChanged);

    // Check if app was opened directly from a notification tap
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final launchResponse =
          await NotificationService.instance.getAppLaunchNotificationDetails();
      if (launchResponse != null && mounted) {
        handleNotificationResponse(launchResponse);
      }
      if (mounted) unawaited(_handleIncomingShare());
    });
  }

  @override
  void dispose() {
    ServiceLocator.instance.navigation.intentNotifier.removeListener(
      _onIntentChanged,
    );
    IncomingShareService.instance.removeListener(_onIncomingShareChanged);
    super.dispose();
  }

  void _onIncomingShareChanged() {
    if (mounted) unawaited(_handleIncomingShare());
  }

  Future<void> _handleIncomingShare() async {
    if (!mounted ||
        _handlingIncomingShare ||
        !IncomingShareService.instance.hasPending) {
      return;
    }
    _handlingIncomingShare = true;
    final sharedFiles = IncomingShareService.instance.pendingFiles;
    final validFiles = <SharedMediaFile>[];

    try {
      for (final sharedFile in sharedFiles) {
        final path = IncomingShareService.localPathFor(sharedFile);
        if (sharedFile.type == SharedMediaType.text ||
            sharedFile.type == SharedMediaType.url) {
          continue;
        }
        try {
          if (await incomingShareFileExists(path)) validFiles.add(sharedFile);
        } catch (error) {
          AppLogger.w(
            'Cannot access incoming file: $error',
            tag: 'IncomingShare',
          );
        }
      }

      if (validFiles.isEmpty) {
        await IncomingShareService.instance.complete(sharedFiles);
        await IncomingShareService.deleteTemporaryFiles(sharedFiles);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This share did not contain a readable file.'),
            ),
          );
        }
        return;
      }

      if (!mounted) {
        await IncomingShareService.instance.complete(sharedFiles);
        await IncomingShareService.deleteTemporaryFiles(sharedFiles);
        return;
      }

      final folders = ServiceLocator.instance.storageRepository.currentFolders;
      final destination = await IncomingShareDestinationSheet.show(
        context,
        fileNames: validFiles
            .map((file) => p.basename(IncomingShareService.localPathFor(file)))
            .toList(),
        folders: folders,
        onCreateFolder: (name, parentId) async {
          final repository = ServiceLocator.instance.storageRepository;
          final result = await repository.createFolder(
            name,
            parentId: parentId,
          );
          final folderId = result.dataOrNull;
          if (folderId == null) return null;
          return repository.getFolder(folderId);
        },
      );

      if (destination == null) {
        await IncomingShareService.instance.complete(sharedFiles);
        await IncomingShareService.deleteTemporaryFiles(sharedFiles);
        return;
      }

      if (!mounted || !ServiceLocator.instance.isInitialized) {
        await IncomingShareService.instance.complete(sharedFiles);
        await IncomingShareService.deleteTemporaryFiles(sharedFiles);
        return;
      }

      final tasks = <UploadTask>[];
      for (final file in validFiles) {
        final path = IncomingShareService.localPathFor(file);
        try {
          final size = await incomingShareFileSize(path);
          tasks.add(
            UploadTask(
              id: const Uuid().v4(),
              path: path,
              name: p.basename(path),
              size: size,
              folderId: destination.folderId,
              isTemporaryCacheFile: true,
            ),
          );
        } catch (error) {
          AppLogger.w(
            'Cannot queue incoming file $path: $error',
            tag: 'IncomingShare',
          );
        }
      }

      await IncomingShareService.instance.complete(sharedFiles);
      for (final file in sharedFiles.where(
        (file) => !validFiles.contains(file),
      )) {
        await IncomingShareService.deleteTemporaryFiles([file]);
      }

      if (!mounted || !ServiceLocator.instance.isInitialized) {
        await IncomingShareService.deleteTemporaryFiles(validFiles);
        return;
      }

      if (tasks.isEmpty) {
        await IncomingShareService.deleteTemporaryFiles(validFiles);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('The shared file could not be queued.'),
            ),
          );
        }
        return;
      }

      context.read<UploadBloc>().add(AddUploads(tasks));
      ServiceLocator.instance.navigation.navigateTo(
        AppDestination.transferUploads,
      );
    } catch (error, stackTrace) {
      AppLogger.e(
        'Incoming share flow failed: $error',
        tag: 'IncomingShare',
        error: error,
        stackTrace: stackTrace,
      );
      await IncomingShareService.instance.complete(sharedFiles);
      await IncomingShareService.deleteTemporaryFiles(sharedFiles);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not prepare the shared files for upload.'),
          ),
        );
      }
    } finally {
      _handlingIncomingShare = false;
      if (mounted && IncomingShareService.instance.hasPending) {
        unawaited(_handleIncomingShare());
      }
    }
  }

  /// Synchronizes active tab with navigation intent changes.
  void _onIntentChanged() {
    final intent = ServiceLocator.instance.navigation.intentNotifier.value;
    if (intent != null) {
      setState(() {
        _currentIndex = intent.shellIndex;
      });
    }
  }

  /// Handles incoming push notification actions and payload taps.
  void handleNotificationResponse(NotificationResponse details) {
    MobileShellNotificationHandler.handle(context, details);
  }

  /// Opens the side navigation drawer.
  void openDrawer() {
    _scaffoldKey.currentState?.openDrawer();
  }

  /// Switches active tab.
  void switchTab(int index) {
    if (index < 0 || index > 4) return;
    if (index == 2) {
      _showAddMenu();
      return;
    }
    if (index == 1 && _currentIndex == 1) {
      final browserBloc = context.read<BrowserBloc>();
      final browserState = browserBloc.state;
      if (browserState.currentFolderId != null ||
          browserState.category != null) {
        HapticFeedback.lightImpact();
        browserBloc.add(LoadDirectory());
      }
      return;
    }
    if (index == _currentIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _currentIndex = index);
  }

  /// Maps an IndexedStack child index back to the shell body tab it reveals.
  ShellTab _visibleTabFor(int activeIndex) {
    switch (activeIndex) {
      case 0:
        return ShellTab.home;
      case 1:
        return ShellTab.files;
      case 2:
        return ShellTab.downloads;
      default:
        return ShellTab.settings;
    }
  }

  /// Getter for current tab index.
  int get currentIndex => _currentIndex;

  /// Optional user override for sidebar expanded state (null = breakpoint default).
  bool? _sidebarExpandedOverride;

  /// Shows floating add/upload modal action dialog/sheet.
  void _showAddMenu() {
    MobileShellActions.showAddMenu(context, currentIndex: _currentIndex);
  }

  /// Reads current cloud storage usage from the local index when available.
  double _readStorageUsedMb() {
    try {
      if (!ServiceLocator.instance.isInitialized) return 0;
      return ServiceLocator.instance.hive.totalSizeMb;
    } catch (_) {
      return 0;
    }
  }

  /// Builds the desktop sidebar with live storage usage updates.
  Widget _buildDesktopSidebar(
    BuildContext context, {
    required int activeTransferTab,
    required String? activeCategory,
    required bool isSidebarExpanded,
  }) {
    Widget buildSidebar() => DesktopSidebar(
          currentIndex: _currentIndex,
          activeTransferTab: activeTransferTab,
          activeCategory: activeCategory,
          isExpanded: isSidebarExpanded,
          storageUsedMb: _readStorageUsedMb(),
          onTabSelected: switchTab,
          onDestinationSelected: (destination) {
            if (destination == AppDestination.files) {
              context.read<BrowserBloc>().add(LoadDirectory());
            }
            ServiceLocator.instance.navigation.navigateTo(destination);
          },
          onCategorySelected: _openCategory,
          onToggleExpanded: () => setState(() {
            _sidebarExpandedOverride = !isSidebarExpanded;
          }),
        );
    try {
      if (ServiceLocator.instance.isInitialized) {
        return ValueListenableBuilder(
          valueListenable: ServiceLocator.instance.hive.filesListenable,
          builder: (_, __, ___) => buildSidebar(),
        );
      }
    } catch (_) {}
    return buildSidebar();
  }

  /// Safely reads active category filter from BrowserBloc if available.
  String? _readActiveCategory(BuildContext context) {
    try {
      return context.watch<BrowserBloc>().state.category;
    } catch (_) {
      return null;
    }
  }

  /// Navigates to the Files tab filtered by [category].
  void _openCategory(String category) {
    context.read<BrowserBloc>().add(LoadDirectory(category: category));
    if (_currentIndex != 1) {
      setState(() => _currentIndex = 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeIndex = _currentIndex > 2
        ? _currentIndex - 1
        : (_currentIndex == 2 ? 0 : _currentIndex);
    final activeTransferTab =
        ServiceLocator.instance.navigation.lastTransferTab;
    final activeCategory = _readActiveCategory(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final layoutSize = AppBreakpoints.fromWidth(constraints.maxWidth);
        final useDesktopChrome = layoutSize != AppLayoutSize.compact;
        final isSidebarExpanded =
            _sidebarExpandedOverride ?? (layoutSize == AppLayoutSize.large);

        final content = TabVisibilityScope(
          visibleTab: _visibleTabFor(activeIndex),
          child: IndexedStack(
            index: activeIndex,
            children: [
              HeroMode(enabled: activeIndex == 0, child: const HomeScreen()),
              HeroMode(enabled: activeIndex == 1, child: const BrowserScreen()),
              HeroMode(
                enabled: activeIndex == 2,
                child: const DownloadsScreen(),
              ),
              HeroMode(
                enabled: activeIndex == 3,
                child: const SettingsScreen(),
              ),
            ],
          ),
        );

        return AdaptiveScope(
          layoutSize: layoutSize,
          isSidebarExpanded: isSidebarExpanded,
          onToggleSidebar: () => setState(() {
            _sidebarExpandedOverride = !isSidebarExpanded;
          }),
          child: Scaffold(
            key: _scaffoldKey,
            drawer: useDesktopChrome
                ? null
                : AppDrawer(
                    currentIndex: _currentIndex,
                    onTabSelected: switchTab,
                  ),
            body: useDesktopChrome
                ? Row(
                    children: [
                      _buildDesktopSidebar(
                        context,
                        activeTransferTab: activeTransferTab,
                        activeCategory: activeCategory,
                        isSidebarExpanded: isSidebarExpanded,
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: Theme.of(context)
                            .extension<AppColorsExtension>()!
                            .borderSubtle,
                      ),
                      Expanded(child: content),
                    ],
                  )
                : content,
            bottomNavigationBar: useDesktopChrome
                ? null
                : MobileNavBar(currentIndex: _currentIndex, onTap: switchTab),
          ),
        );
      },
    );
  }
}
