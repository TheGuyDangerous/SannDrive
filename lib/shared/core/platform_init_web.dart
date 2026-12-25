import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Web start-up: the local index uses SQLite compiled to WebAssembly
/// (web/sqlite3.wasm), stored in IndexedDB.
Future<void> initPlatform() async {
  databaseFactory = databaseFactoryFfiWebNoWebWorker;
}
