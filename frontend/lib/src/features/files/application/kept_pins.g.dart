// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'kept_pins.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept items and the space they use. Empty on the web, which has no engine.

@ProviderFor(keptPins)
final keptPinsProvider = KeptPinsProvider._();

/// Kept items and the space they use. Empty on the web, which has no engine.

final class KeptPinsProvider
    extends
        $FunctionalProvider<AsyncValue<KeptPins>, KeptPins, FutureOr<KeptPins>>
    with $FutureModifier<KeptPins>, $FutureProvider<KeptPins> {
  /// Kept items and the space they use. Empty on the web, which has no engine.
  KeptPinsProvider._()
    : super(
        from: null,
        argument: null,
        retry: _noRetry,
        name: r'keptPinsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keptPinsHash();

  @$internal
  @override
  $FutureProviderElement<KeptPins> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<KeptPins> create(Ref ref) {
    return keptPins(ref);
  }
}

String _$keptPinsHash() => r'1ae713c4d4ea29a68f9f601bf372d86e08bdee36';
