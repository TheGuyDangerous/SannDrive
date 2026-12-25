import 'td_transport.dart';

/// Platforms without dart:ffi (the web) have no native TDLib; a tdweb
/// transport can be plugged in through `td_transport_loader.dart`.
TdTransport? openTdTransport() => null;
