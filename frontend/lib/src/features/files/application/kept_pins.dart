import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/location_models.dart';
import 'files_providers.dart';

part 'kept_pins.g.dart';

/// A failed read shows its message at once, as the listings do.
Duration? _noRetry(int retryCount, Object error) => null;

/// Kept items and the space they use. Empty on the web, which has no engine.
@Riverpod(retry: _noRetry)
Future<KeptPins> keptPins(Ref ref) async {
  if (kIsWeb) return const KeptPins();
  return ref.watch(pinsServiceProvider).list();
}
