// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'passkey_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The prompt this build can show. Tests replace it with a fake.

@ProviderFor(passkeyPlatform)
final passkeyPlatformProvider = PasskeyPlatformProvider._();

/// The prompt this build can show. Tests replace it with a fake.

final class PasskeyPlatformProvider
    extends
        $FunctionalProvider<PasskeyPlatform, PasskeyPlatform, PasskeyPlatform>
    with $Provider<PasskeyPlatform> {
  /// The prompt this build can show. Tests replace it with a fake.
  PasskeyPlatformProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'passkeyPlatformProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$passkeyPlatformHash();

  @$internal
  @override
  $ProviderElement<PasskeyPlatform> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PasskeyPlatform create(Ref ref) {
    return passkeyPlatform(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PasskeyPlatform value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PasskeyPlatform>(value),
    );
  }
}

String _$passkeyPlatformHash() => r'908667c78a9c2cb19aaeba0cc1180076b9f12492';

/// The account's passkeys and security keys. Screens invalidate it after a
/// change.

@ProviderFor(accountPasskeys)
final accountPasskeysProvider = AccountPasskeysProvider._();

/// The account's passkeys and security keys. Screens invalidate it after a
/// change.

final class AccountPasskeysProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AccountPasskey>>,
          List<AccountPasskey>,
          FutureOr<List<AccountPasskey>>
        >
    with
        $FutureModifier<List<AccountPasskey>>,
        $FutureProvider<List<AccountPasskey>> {
  /// The account's passkeys and security keys. Screens invalidate it after a
  /// change.
  AccountPasskeysProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountPasskeysProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountPasskeysHash();

  @$internal
  @override
  $FutureProviderElement<List<AccountPasskey>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<AccountPasskey>> create(Ref ref) {
    return accountPasskeys(ref);
  }
}

String _$accountPasskeysHash() => r'09f1eb9fad462431a2185e13f437e774ce006c5f';
