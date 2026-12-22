import 'current_device_name_stub.dart'
    if (dart.library.io) 'current_device_name_io.dart'
    as platform;

/// The friendly device name the platform reports (computers and phones), or
/// null when the platform has no name. The caller chooses the fallback.
Future<String?> currentDeviceName() => platform.readDeviceName();
