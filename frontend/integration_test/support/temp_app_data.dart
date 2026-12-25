import 'temp_app_data_stub.dart'
    if (dart.library.io) 'temp_app_data_io.dart'
    as implementation;

/// Points the app's data paths at a temporary folder before the app starts,
/// so an integration journey never reads or changes the real app data of the
/// person running it.
Future<void> useTemporaryAppData() => implementation.useTemporaryAppData();
