import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// Whether the app runs natively on a desktop OS (sqflite over FFI, window
/// management). Never true on the web.
bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Whether to show the desktop file-manager layout instead of the phone one.
/// Follows [defaultTargetPlatform], so desktop browsers get it too and tests
/// can switch it with `debugDefaultTargetPlatformOverride`.
bool get useDesktopLayout => switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux =>
        true,
      _ => false,
    };
