import 'package:flutter/material.dart';

import '../common/auth_shell.dart';
import '../common/login_steps.dart';

/// Phone sign-in: Telegram number, login code, two-step password.
class MobileLogin extends StatelessWidget {
  const MobileLogin({super.key});

  @override
  Widget build(BuildContext context) {
    return const AuthShell(
      desktop: false,
      child: LoginSteps(tonalButton: true),
    );
  }
}
