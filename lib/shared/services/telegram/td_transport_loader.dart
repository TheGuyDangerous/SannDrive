library;

export 'td_transport_unavailable.dart'
    if (dart.library.ffi) 'tdlib_ffi.dart'
    if (dart.library.js_interop) 'tdweb/tdweb_browser.dart'
    show openTdTransport;
