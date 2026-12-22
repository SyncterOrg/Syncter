// Files Locations exports: native through the engine library, web through a
// stub that reports the platform as unsupported.
export 'locations_bridge_web.dart'
    if (dart.library.io) 'locations_bridge_io.dart';
