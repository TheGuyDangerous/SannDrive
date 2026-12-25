import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'td_transport.dart';

typedef _CreateClientIdC = Int32 Function();
typedef _CreateClientIdDart = int Function();
typedef _SendC = Void Function(Int32 clientId, Pointer<Utf8> request);
typedef _SendDart = void Function(int clientId, Pointer<Utf8> request);
typedef _ReceiveC = Pointer<Utf8> Function(Double timeout);
typedef _ReceiveDart = Pointer<Utf8> Function(double timeout);
typedef _ExecuteC = Pointer<Utf8> Function(Pointer<Utf8> request);
typedef _ExecuteDart = Pointer<Utf8> Function(Pointer<Utf8> request);

/// Raw bindings to the `tdjson` shared library.
class TdLib {
  TdLib._(DynamicLibrary lib)
      : _createClientId =
            lib.lookupFunction<_CreateClientIdC, _CreateClientIdDart>(
                'td_create_client_id'),
        _send = lib.lookupFunction<_SendC, _SendDart>('td_send'),
        _receive = lib.lookupFunction<_ReceiveC, _ReceiveDart>('td_receive'),
        _execute = lib.lookupFunction<_ExecuteC, _ExecuteDart>('td_execute');

  final _CreateClientIdDart _createClientId;
  final _SendDart _send;
  final _ReceiveDart _receive;
  final _ExecuteDart _execute;

  static TdLib? _instance;
  static bool _attempted = false;

  /// Loads the bundled library once; null when it isn't shipped for this
  /// platform or build.
  static TdLib? tryLoad() {
    if (_attempted) return _instance;
    _attempted = true;
    for (final open in _candidates()) {
      try {
        return _instance = TdLib._(open());
      } catch (_) {
        // Not there (or missing symbols): try the next location.
      }
    }
    return null;
  }

  // Where a build may put tdjson: next to the executable (Windows, Linux,
  // Android jniLibs), inside the app bundle (macOS/iOS, as a dylib or a
  // framework), or linked statically into the binary.
  static List<DynamicLibrary Function()> _candidates() {
    if (Platform.isWindows) return [() => DynamicLibrary.open('tdjson.dll')];
    if (Platform.isMacOS) {
      return [
        () => DynamicLibrary.open('libtdjson.dylib'),
        () => DynamicLibrary.open(
            '@executable_path/../Frameworks/libtdjson.dylib'),
        () => DynamicLibrary.open(
            '@executable_path/../Frameworks/tdjson.framework/tdjson'),
        DynamicLibrary.process,
      ];
    }
    if (Platform.isIOS) {
      return [
        () => DynamicLibrary.open(
            '@executable_path/Frameworks/tdjson.framework/tdjson'),
        () =>
            DynamicLibrary.open('@executable_path/Frameworks/libtdjson.dylib'),
        DynamicLibrary.process,
      ];
    }
    return [() => DynamicLibrary.open('libtdjson.so')];
  }

  int createClientId() => _createClientId();

  void send(int clientId, Map<String, dynamic> request) {
    final ptr = jsonEncode(request).toNativeUtf8();
    try {
      _send(clientId, ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  String? receiveRaw(double timeout) {
    final ptr = _receive(timeout);
    if (ptr == nullptr) return null;
    return ptr.toDartString();
  }

  Map<String, dynamic>? execute(Map<String, dynamic> request) {
    final ptr = jsonEncode(request).toNativeUtf8();
    try {
      final out = _execute(ptr);
      if (out == nullptr) return null;
      return jsonDecode(out.toDartString()) as Map<String, dynamic>;
    } finally {
      malloc.free(ptr);
    }
  }
}

// td_receive must never be called from two threads at once, so the whole
// process shares a single receive loop in a background isolate. It decodes
// the JSON there to keep that work off the UI isolate.
void _receiveLoop(SendPort port) {
  final td = TdLib.tryLoad();
  if (td == null) return;
  while (true) {
    final raw = td.receiveRaw(1.0);
    if (raw == null) continue;
    try {
      port.send(jsonDecode(raw));
    } catch (_) {
      // Ignore a malformed event rather than killing the loop.
    }
  }
}

/// [TdTransport] over the native `tdjson` library.
class FfiTdTransport implements TdTransport {
  FfiTdTransport._(this._td);

  final TdLib _td;
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  ReceivePort? _port;

  static FfiTdTransport? _shared;

  /// The process-wide transport, or null when TDLib isn't bundled.
  static FfiTdTransport? shared() {
    final existing = _shared;
    if (existing != null) return existing;
    final td = TdLib.tryLoad();
    if (td == null) return null;
    return _shared = FfiTdTransport._(td);
  }

  void _ensureReceiving() {
    if (_port != null) return;
    final port = ReceivePort();
    _port = port;
    port.listen((message) {
      if (message is Map) _events.add(message.cast<String, dynamic>());
    });
    Isolate.spawn(_receiveLoop, port.sendPort, debugName: 'tdlib-receive');
  }

  @override
  int createClientId() {
    _ensureReceiving();
    return _td.createClientId();
  }

  @override
  void send(int clientId, Map<String, dynamic> request) =>
      _td.send(clientId, request);

  @override
  Map<String, dynamic>? execute(Map<String, dynamic> request) =>
      _td.execute(request);

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;
}

/// Entry point used through `td_transport_loader.dart`.
TdTransport? openTdTransport() => FfiTdTransport.shared();
