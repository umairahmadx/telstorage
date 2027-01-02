/*
 * File: app_breakpoints.dart
 * Description: Canonical Material 3 responsive breakpoints and AdaptiveScope InheritedWidget for TelStorage.
 */

import 'package:flutter/material.dart';

/// Canonical window size classes matching Material Design 3 adaptive guidance.
enum AppLayoutSize {
  /// Phone portrait (< 600 logical px).
  compact,

  /// Tablet portrait / small landscape (600..839 logical px).
  medium,

  /// Tablet landscape / small laptop (840..1199 logical px).
  expanded,

  /// Desktop widescreen (>= 1200 logical px).
  large,
}

/// Centralized width thresholds used across TelStorage adaptive layouts.
abstract final class AppBreakpoints {
  /// Minimum width for medium layouts (switches bottom bar to side rail).
  static const double medium = 600;

  /// Minimum width for expanded multi-pane / table layouts.
  static const double expanded = 840;

  /// Minimum width for full desktop sidebar + optional docked inspector pane.
  static const double large = 1200;

  /// Default comfortable maximum width for centered desktop content dashboards.
  static const double maxContentWidth = 1280;

  /// Default maximum width for centered desktop modals and dialogs.
  static const double maxModalWidth = 480;

  /// Resolves an [AppLayoutSize] for the given logical viewport [width].
  static AppLayoutSize fromWidth(double width) {
    if (width >= large) return AppLayoutSize.large;
    if (width >= expanded) return AppLayoutSize.expanded;
    if (width >= medium) return AppLayoutSize.medium;
    return AppLayoutSize.compact;
  }
}

/// Propagates the active [AppLayoutSize] and optional sidebar/search hooks down the widget tree.
class AdaptiveScope extends InheritedWidget {
  /// Current layout size derived from the enclosing shell or window width.
  final AppLayoutSize layoutSize;

  /// Whether the desktop side navigation rail is currently expanded.
  final bool isSidebarExpanded;

  /// Optional callback to request focusing the active screen's search field.
  final VoidCallback? onToggleSidebar;

  /// Constructs AdaptiveScope.
  const AdaptiveScope({
    super.key,
    required this.layoutSize,
    this.isSidebarExpanded = false,
    this.onToggleSidebar,
    required super.child,
  });

  /// Retrieves the nearest [AdaptiveScope] ancestor, if any.
  static AdaptiveScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AdaptiveScope>();
  }

  /// Resolves the active [AppLayoutSize], falling back to [MediaQuery.sizeOf].
  static AppLayoutSize sizeOf(BuildContext context) {
    final scope = maybeOf(context);
    if (scope != null) return scope.layoutSize;
    return AppBreakpoints.fromWidth(MediaQuery.sizeOf(context).width);
  }

  @override
  bool updateShouldNotify(AdaptiveScope oldWidget) {
    return layoutSize != oldWidget.layoutSize ||
        isSidebarExpanded != oldWidget.isSidebarExpanded;
  }
}

/// Ergonomic adaptive layout getters on [BuildContext].
extension AdaptiveLayoutContext on BuildContext {
  /// Active [AppLayoutSize] resolved from [AdaptiveScope] or screen width.
  AppLayoutSize get layoutSize => AdaptiveScope.sizeOf(this);

  /// True for compact mobile layouts (< 600px).
  bool get isCompactLayout => layoutSize == AppLayoutSize.compact;

  /// True when side navigation chrome is active (>= 600px; hides hamburger menu).
  bool get isDesktopChrome => layoutSize != AppLayoutSize.compact;

  /// True for expanded landscape and desktop layouts (>= 840px).
  bool get isExpandedLayout =>
      layoutSize == AppLayoutSize.expanded || layoutSize == AppLayoutSize.large;

  /// True for large desktop layouts (>= 1200px).
  bool get isLargeDesktop => layoutSize == AppLayoutSize.large;
}
