// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'used_without_account.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the person chose to use this device without an account: its vault
/// has a recovery key that they saved and that still works. A vault made for
/// an account keeps a key nobody has seen. The browser has no vault.

@ProviderFor(usedWithoutAccount)
final usedWithoutAccountProvider = UsedWithoutAccountProvider._();

/// Whether the person chose to use this device without an account: its vault
/// has a recovery key that they saved and that still works. A vault made for
/// an account keeps a key nobody has seen. The browser has no vault.

final class UsedWithoutAccountProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether the person chose to use this device without an account: its vault
  /// has a recovery key that they saved and that still works. A vault made for
  /// an account keeps a key nobody has seen. The browser has no vault.
  UsedWithoutAccountProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'usedWithoutAccountProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$usedWithoutAccountHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return usedWithoutAccount(ref);
  }
}

String _$usedWithoutAccountHash() =>
    r'8335c9208e115976665410f165d89a09a344458c';
