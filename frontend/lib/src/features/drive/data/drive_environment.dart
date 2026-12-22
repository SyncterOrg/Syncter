// Reads one environment variable on desktop; web has none.
export 'drive_environment_web.dart'
    if (dart.library.io) 'drive_environment_io.dart';
