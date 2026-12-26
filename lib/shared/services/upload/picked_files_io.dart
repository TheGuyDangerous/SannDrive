import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';

Future<List<String>> pickUploadPaths() async {
  final result = await FilePicker.platform.pickFiles(allowMultiple: true);
  if (result == null) return const [];
  return [
    for (final f in result.files)
      if (f.path != null) f.path!
  ];
}

Future<List<String>> droppedUploadPaths(DropDoneDetails detail) async =>
    [for (final f in detail.files) f.path];

int localFileSize(String path) {
  try {
    return File(path).lengthSync();
  } catch (_) {
    return 0;
  }
}
