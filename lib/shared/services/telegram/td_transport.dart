/// The JSON interface of TDLib (`td_json_client`), independent of how the
/// native library is reached.
///
/// The native implementation lives in `tdlib_ffi.dart` (dart:ffi); a web
/// implementation can provide the same contract on top of tdweb. Tests use a
/// scripted fake, so nothing above this layer needs the real library.
abstract interface class TdTransport {
  /// Creates a new TDLib instance and returns its client identifier.
  ///
  /// TDLib only starts emitting updates for the client once it has received
  /// its first request.
  int createClientId();

  /// Sends an asynchronous request to the TDLib instance [clientId].
  ///
  /// The response, and every update for that client, arrives on [events]
  /// with an `@client_id` field; a request's `@extra` is echoed back.
  void send(int clientId, Map<String, dynamic> request);

  /// Runs a request that TDLib documents as "can be called synchronously"
  /// (logging, parsing helpers). Returns null when TDLib returns nothing.
  Map<String, dynamic>? execute(Map<String, dynamic> request);

  /// Responses and updates for every client created through this transport.
  Stream<Map<String, dynamic>> get events;
}
