/*
 * File: app_search_field.dart
 * Description: Centralized rounded search input field with optional margin and height overrides for desktop headers.
 */

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Shared rounded search input used on mobile screens and desktop toolbars.
class AppSearchField extends StatelessWidget {
  /// Placeholder label shown when input is empty.
  final String hintText;

  /// Callback invoked whenever text changes.
  final ValueChanged<String>? onChanged;

  /// Optional text editing controller.
  final TextEditingController? controller;

  /// Whether input receives focus immediately.
  final bool autofocus;

  /// Outer padding surrounding the input pill.
  final EdgeInsetsGeometry margin;

  /// Visual height of the input container.
  final double height;

  /// Constructs AppSearchField.
  const AppSearchField({
    super.key,
    required this.hintText,
    this.onChanged,
    this.controller,
    this.autofocus = false,
    this.margin = const EdgeInsets.fromLTRB(20, 10, 20, 16),
    this.height = 50,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return Padding(
      padding: margin,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: TextField(
          controller: controller,
          autofocus: autofocus,
          onChanged: onChanged,
          style: TextStyle(color: colors.textPrimary, fontSize: 14),
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: TextStyle(color: colors.textTertiary, fontSize: 13),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: colors.textTertiary,
              size: 19,
            ),
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(
              vertical: (height - 20) / 2,
            ),
          ),
        ),
      ),
    );
  }
}
