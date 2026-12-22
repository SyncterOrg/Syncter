import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

/// Keep on this device: pins a connection item, removes a pin, and sets the
/// space limit.
class PinsService {
  const PinsService(this._invoke);

  final LocationsInvoker _invoke;

  Future<KeptPins> list() async {
    final data = await callEngine(_invoke, 'pins', '');
    return KeptPins.fromJson(data);
  }

  /// Keeps the connection item [id] on this device. Its copy fills in the
  /// background.
  Future<KeptPin> pin(String id) async {
    final data = await callEngine(_invoke, 'pin', jsonEncode({'id': id}));
    // The pin is under `pin`, or is the answer itself.
    return KeptPin.fromJson(
      Map<String, dynamic>.from(data['pin'] as Map? ?? data),
    );
  }

  /// Stops keeping [pinId] and removes its copy from this device.
  Future<void> unpin(String pinId) async {
    await callEngine(_invoke, 'unpin', jsonEncode({'id': pinId}));
  }

  /// Sets the space for kept items. 0 removes the limit.
  Future<void> setLimit(int bytes) async {
    await callEngine(
      _invoke,
      'setPinLimit',
      jsonEncode({'limit_bytes': bytes}),
    );
  }
}
