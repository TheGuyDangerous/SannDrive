/// Picks the TDLib transport for the current platform without importing
/// dart:ffi where it doesn't exist: tdjson over dart:ffi on native, tdweb
/// (TDLib compiled to WebAssembly) in the browser.
library;

export 'td_transport_unavailable.dart'
    if (dart.library.ffi) 'tdlib_ffi.dart'
    if (dart.library.js_interop) 'tdweb/tdweb_browser.dart'
    show openTdTransport;
