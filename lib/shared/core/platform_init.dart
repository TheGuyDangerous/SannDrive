// Per-platform start-up work, run by main() before the app starts.
export 'platform_init_io.dart'
    if (dart.library.js_interop) 'platform_init_web.dart';
