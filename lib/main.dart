import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'shared/core/platform_init.dart';
import 'shared/services/telegram/td_transport_loader.dart';

void _configureTdlib() {
  final td = openTdTransport();
  if (td == null) {
    debugPrint('tdjson: not bundled in this build');
    return;
  }
  // TDLib logs to stderr; keep it to errors and warnings.
  td.execute({'@type': 'setLogVerbosityLevel', 'new_verbosity_level': 1});
  if (kDebugMode) {
    final version = td.execute({'@type': 'getOption', 'name': 'version'});
    debugPrint('tdjson: loaded, TDLib version ${version?['value']}');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  _configureTdlib();

  await initPlatform();

  runApp(const ProviderScope(child: SannDriveApp()));
}
