import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'form_factor.dart';

Future<void> initPlatform() async {
  if (isDesktopPlatform) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1180, 760),
        minimumSize: Size(900, 620),
        center: true,
        title: 'SannDrive',
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
}
