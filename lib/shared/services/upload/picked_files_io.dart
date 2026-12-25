import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';

/// Opens the system file picker and returns the picked files' paths.
Future<List<String>> pickUploadPaths() async {
  final result = await FilePicker.platform.pickFiles(allowMultiple: true);
  if (result == null) return const [];
  return [
    for (final f in result.files)
      if (f.path != null) f.path!
  ];
}

/// The paths of files dropped onto the window.
Future<List<String>> droppedUploadPaths(DropDoneDetails detail) async =>
    [for (final f in detail.files) f.path];

/// Size in bytes of the file at [path], or 0 when it can't be read.
int localFileSize(String path) {
  try {
    return File(path).lengthSync();
  } catch (_) {
    return 0;
  }
}
