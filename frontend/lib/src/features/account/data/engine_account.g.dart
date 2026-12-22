// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'engine_account.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The engine account wrapper. The server address comes from the app's saved
/// settings.

@ProviderFor(engineAccount)
final engineAccountProvider = EngineAccountProvider._();

/// The engine account wrapper. The server address comes from the app's saved
/// settings.

final class EngineAccountProvider
    extends $FunctionalProvider<EngineAccount, EngineAccount, EngineAccount>
    with $Provider<EngineAccount> {
  /// The engine account wrapper. The server address comes from the app's saved
  /// settings.
  EngineAccountProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'engineAccountProvider',
        isAutoDispose: true,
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

String _$engineAccountHash() => r'1a5d02a641fa4ff19684e61039305581970f1010';
