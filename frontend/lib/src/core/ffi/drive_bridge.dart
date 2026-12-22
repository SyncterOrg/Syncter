// Desktop drive exports: native through the engine library, web through a
// stub that reports the platform as unsupported.
export 'drive_bridge_web.dart' if (dart.library.io) 'drive_bridge_io.dart';
