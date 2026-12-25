/// Picks the TDLib transport for the current platform without importing
/// dart:ffi where it doesn't exist.
library;

export 'td_transport_unavailable.dart' if (dart.library.ffi) 'tdlib_ffi.dart'
    show openTdTransport;
