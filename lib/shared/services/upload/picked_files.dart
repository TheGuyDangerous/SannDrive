// Picking files to upload. Native platforms use file paths; the browser has
// none, so the web version registers picked files with the tdweb bridge and
// returns pseudo-paths (see telegram/tdweb/tdweb_js.dart).
export 'picked_files_io.dart'
    if (dart.library.js_interop) 'picked_files_web.dart';
