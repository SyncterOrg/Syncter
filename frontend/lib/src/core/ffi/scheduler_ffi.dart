/// Raw scheduler FFI call: one JSON request string in, one JSON envelope
/// string out.
///
/// Native bindings release the returned C string with `FreeCString` exactly
/// once. Tests replace this with a fake that returns envelope JSON.
abstract interface class SchedulerFfi {
  String invoke(String export, String? inputJson);
}
