import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import '../../shared/core/env.dart';
import '../../shared/core/form_factor.dart';
import '../../theme/app_theme.dart';
import '../../theme/desktop_theme.dart';
import 'brand_mark.dart';

/// The frame around the sign-in and setup screens: a centred card on
/// desktop (TelDrive style), the brand page on phones (Freelexity style).
class AuthShell extends StatelessWidget {
  const AuthShell({super.key, required this.child, this.desktop});

  final Widget child;

  /// Forces one layout; null follows [useDesktopLayout].
  final bool? desktop;

  @override
  Widget build(BuildContext context) {
    return (desktop ?? useDesktopLayout)
        ? _DesktopShell(child: child)
        : _MobileShell(child: child);
  }
}

class _MobileShell extends StatelessWidget {
  const _MobileShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: GridBackdrop()),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.page, vertical: 40),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: BrandMark(size: 68)),
                      const SizedBox(height: AppSpace.base),
                      Center(
                        child: Text(Env.appName,
                            style: AppText.wordmark(context, size: 22)),
                      ),
                      const SizedBox(height: 4),
                      Center(
                        child: Text(Env.tagline, style: AppText.meta(context)),
                      ),
                      const SizedBox(height: AppSpace.section),
                      child,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopShell extends StatelessWidget {
  const _DesktopShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: DesktopTheme.dark,
      child: Builder(builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        final text = Theme.of(context).textTheme;
        return Scaffold(
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Container(
                width: 440,
                padding: const EdgeInsets.fromLTRB(36, 40, 36, 28),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(Iconsax.cloud,
                            size: 30, color: scheme.primary),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Text(Env.appName,
                          style: text.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w500)),
                    ),
                    const SizedBox(height: 24),
                    child,
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
