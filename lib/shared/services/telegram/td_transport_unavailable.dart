import 'td_transport.dart';

/// Platforms with neither dart:ffi nor a browser have no TDLib transport.
TdTransport? openTdTransport() => null;
