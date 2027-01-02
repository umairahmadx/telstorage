/*
 * File: login_desktop_layout.dart
 * Description: Centered split-card desktop and landscape login layout reusing the LoginScreen form.
 */

import 'package:flutter/material.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/adaptive/app_breakpoints.dart';

/// Centered split-card desktop login container with branded hero column and form pane.
class LoginDesktopLayout extends StatelessWidget {
  /// Entrance fade animation shared with LoginScreen.
  final Animation<double> fadeAnimation;

  /// Branded logo widget supplied by LoginScreen.
  final Widget logo;

  /// Login form widget supplied by LoginScreen.
  final Widget form;

  /// Constructs LoginDesktopLayout.
  const LoginDesktopLayout({
    super.key,
    required this.fadeAnimation,
    required this.logo,
    required this.form,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => FocusScope.of(context).unfocus(),
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: colors.heroGradient,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          Positioned(
            top: -80,
            right: -60,
            child: _glowCircle(320, colors.textPrimary.withAlpha(10)),
          ),
          Positioned(
            bottom: -80,
            left: -60,
            child: _glowCircle(280, AppColors.primary.withAlpha(32)),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: FadeTransition(
                opacity: fadeAnimation,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Material(
                    color: colors.bgSurface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                      side: BorderSide(color: colors.borderSubtle),
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (context.isExpandedLayout)
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(44),
                                decoration: BoxDecoration(
                                  color: colors.bgPrimary,
                                  border: Border(
                                    right:
                                        BorderSide(color: colors.borderSubtle),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    logo,
                                    const SizedBox(height: 28),
                                    Text(
                                      'TelStorage',
                                      style: Theme.of(context)
                                          .textTheme
                                          .displayLarge
                                          ?.copyWith(color: colors.textPrimary),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Your private unlimited cloud drive, accessible from mobile, web, and desktop.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                              color: colors.textSecondary),
                                    ),
                                    const SizedBox(height: 36),
                                    _featureBullet(
                                      colors,
                                      Icons.all_inclusive_rounded,
                                      'Unlimited Telegram-backed storage',
                                    ),
                                    const SizedBox(height: 12),
                                    _featureBullet(
                                      colors,
                                      Icons.lock_outline_rounded,
                                      'Encrypted credentials & chunk integrity',
                                    ),
                                    const SizedBox(height: 12),
                                    _featureBullet(
                                      colors,
                                      Icons.devices_rounded,
                                      'Seamless sync across Web, Linux & Windows',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(44),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!context.isExpandedLayout) ...[
                                    logo,
                                    const SizedBox(height: 20),
                                  ],
                                  Text(
                                    'Welcome back',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineLarge
                                        ?.copyWith(
                                          color: colors.textPrimary,
                                          fontWeight: FontWeight.w800,
                                        ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Sign in to your cloud drive',
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 28),
                                  form,
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Renders a concise feature row inside the desktop login hero pane.
  Widget _featureBullet(
    AppColorsExtension colors,
    IconData icon,
    String text,
  ) {
    return Row(
      children: [
        Icon(icon, size: 18, color: colors.brandPrimary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
        ),
      ],
    );
  }

  /// Builds circular decorative ambient glow.
  Widget _glowCircle(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}
