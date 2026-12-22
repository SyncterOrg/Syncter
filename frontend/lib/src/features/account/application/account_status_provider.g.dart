// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_status_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The engine's account state for this device. Screens that depend on a
/// session read it; a sign-in or sign-out invalidates it.

@ProviderFor(engineAccountStatus)
final engineAccountStatusProvider = EngineAccountStatusProvider._();

/// The engine's account state for this device. Screens that depend on a
/// session read it; a sign-in or sign-out invalidates it.

final class EngineAccountStatusProvider
    extends
        $FunctionalProvider<
          AsyncValue<EngineAccountStatus>,
          EngineAccountStatus,
          FutureOr<EngineAccountStatus>
        >
    with
        $FutureModifier<EngineAccountStatus>,
        $FutureProvider<EngineAccountStatus> {
  /// The engine's account state for this device. Screens that depend on a
  /// session read it; a sign-in or sign-out invalidates it.
  EngineAccountStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'engineAccountStatusProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$engineAccountStatusHash();

  @$internal
  @override
  $FutureProviderElement<EngineAccountStatus> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<EngineAccountStatus> create(Ref ref) {
    return engineAccountStatus(ref);
  }
}

String _$engineAccountStatusHash() =>
    r'dc476a2e9d8aaf09797f9d83941d2b355cde3a35';
