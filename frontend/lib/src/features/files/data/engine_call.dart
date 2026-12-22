import '../domain/location_models.dart';

/// Calls one engine export by short name and returns its JSON envelope.
typedef LocationsInvoker = Future<Map<String, dynamic>> Function(
  String method,
  String payload,
);

/// Runs one export and returns its `data`. Throws [LocationsException] for a
/// failed envelope, so callers handle engine codes, not envelope shapes.
Future<Map<String, dynamic>> callEngine(
  LocationsInvoker invoke,
  String method,
  String payload,
) async {
  final envelope = await invoke(method, payload);
  if (envelope['success'] != true) {
    throw LocationsException(
      envelope['code'] as String? ?? 'UNKNOWN',
      envelope['error'] as String? ?? '',
    );
  }
  return Map<String, dynamic>.from(envelope['data'] as Map? ?? const {});
}
