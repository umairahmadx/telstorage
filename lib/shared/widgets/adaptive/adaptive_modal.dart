/*
 * File: adaptive_modal.dart
 * Description: Adaptive modal helper presenting a bottom sheet on compact screens and a centered dialog on desktop/landscape.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'app_breakpoints.dart';

/// Displays [builder] as a modal bottom sheet on compact screens or a centered dialog on medium+ viewports.
Future<T?> showAdaptiveModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = AppBreakpoints.maxModalWidth,
  bool isScrollControlled = true,
  bool barrierDismissible = true,
}) {
  if (context.isCompactLayout) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      isDismissible: barrierDismissible,
      backgroundColor: Colors.transparent,
      builder: builder,
    );
  }

  final colors = Theme.of(context).extension<AppColorsExtension>()!;
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
        ),
        child: Material(
          color: colors.bgSurface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: colors.borderSubtle),
          ),
          child: builder(ctx),
        ),
      ),
    ),
  );
}
