// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'engine_account.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The engine account wrapper. The server address comes from the app's saved
/// settings.
///
/// Kept for the app's life: an ended session is reported once, on the wrapper
/// that made the call, so every caller must share one.

@ProviderFor(engineAccount)
final engineAccountProvider = EngineAccountProvider._();

/// The engine account wrapper. The server address comes from the app's saved
/// settings.
///
/// Kept for the app's life: an ended session is reported once, on the wrapper
/// that made the call, so every caller must share one.

final class EngineAccountProvider
    extends $FunctionalProvider<EngineAccount, EngineAccount, EngineAccount>
    with $Provider<EngineAccount> {
  /// The engine account wrapper. The server address comes from the app's saved
  /// settings.
  ///
  /// Kept for the app's life: an ended session is reported once, on the wrapper
  /// that made the call, so every caller must share one.
  EngineAccountProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'engineAccountProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$engineAccountHash();

  @$internal
  @override
  $ProviderElement<EngineAccount> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  EngineAccount create(Ref ref) {
    return engineAccount(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(EngineAccount value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<EngineAccount>(value),
    );
  }
}

String _$engineAccountHash() => r'1c55be4b1b6a8133a8976808e15973fbd1e49c6b';
