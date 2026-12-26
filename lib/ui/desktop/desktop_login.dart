import 'package:flutter/material.dart';

import '../common/auth_shell.dart';
import '../common/login_steps.dart';

class DesktopLogin extends StatelessWidget {
  const DesktopLogin({super.key});

  @override
  Widget build(BuildContext context) {
    return const AuthShell(desktop: true, child: LoginSteps());
  }
}
