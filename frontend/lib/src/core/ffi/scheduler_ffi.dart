/// Raw scheduler FFI call: one JSON request string in, one JSON envelope
/// string out.
///
/// Native bindings release the returned C string with `FreeCString` exactly
/// once. Tests replace this with a fake that returns envelope JSON.
abstract interface class SchedulerFfi {
  String invoke(String export, String? inputJson);
}

/// A binding that can also call away from the UI thread, for calls that may
/// wait for the database or for running work.
abstract interface class BackgroundSchedulerFfi implements SchedulerFfi {
  Future<String> invokeInBackground(String export, String? inputJson);
}
