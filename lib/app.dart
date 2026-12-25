import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'shared/controllers/auth_controller.dart';
import 'shared/controllers/setup_controller.dart';
import 'shared/core/env.dart';
import 'shared/core/form_factor.dart';
import 'shared/services/telegram/tg_client.dart';
import 'theme/app_theme.dart';
import 'ui/common/brand_mark.dart';
import 'ui/common/setup_screens.dart';
import 'ui/desktop/desktop_home.dart';
import 'ui/desktop/desktop_login.dart';
import 'ui/mobile/mobile_home.dart';
import 'ui/mobile/mobile_login.dart';

class SannDriveApp extends StatelessWidget {
  const SannDriveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: Env.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const RootGate(),
    );
  }
}

/// Routes by setup (credentials + TDLib), then by Telegram login state.
class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stage = ref.watch(setupControllerProvider.select((s) => s.stage));

    final Widget child = switch (stage) {
      SetupStage.loading => const _Splash(),
      SetupStage.noCredentials => const NoCredentialsScreen(),
      SetupStage.engineUnavailable => const EngineUnavailableScreen(),
      SetupStage.ready => const _AuthGate(),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: child,
    );
  }
}

class _AuthGate extends ConsumerStatefulWidget {
  const _AuthGate();

  @override
  ConsumerState<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<_AuthGate> {
  // Until TDLib reports a first real state, a returning user would see the
  // login card flash before their drive; show the splash instead.
  bool _settled = false;

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final desktop = useDesktopLayout;
    if (auth.stage is! AuthStarting) _settled = true;

    final Widget child;
    if (!_settled) {
      child = const _Splash();
    } else if (auth.authenticated) {
      child = desktop ? const DesktopHome() : const MobileHome();
    } else {
      child = desktop ? const DesktopLogin() : const MobileLogin();
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: child,
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: PulsingBrandMark()));
}
