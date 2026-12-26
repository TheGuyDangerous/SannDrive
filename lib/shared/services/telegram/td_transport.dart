abstract interface class TdTransport {
  int createClientId();

  void send(int clientId, Map<String, dynamic> request);

  Map<String, dynamic>? execute(Map<String, dynamic> request);

  Stream<Map<String, dynamic>> get events;
}
