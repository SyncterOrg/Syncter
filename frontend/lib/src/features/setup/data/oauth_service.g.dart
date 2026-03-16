// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'oauth_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(oAuthService)
const oAuthServiceProvider = OAuthServiceProvider._();

final class OAuthServiceProvider
    extends $FunctionalProvider<OAuthService, OAuthService, OAuthService>
    with $Provider<OAuthService> {
  const OAuthServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'oAuthServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$oAuthServiceHash();

  @$internal
  @override
  $ProviderElement<OAuthService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  OAuthService create(Ref ref) {
    return oAuthService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(OAuthService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<OAuthService>(value),
    );
  }
}

String _$oAuthServiceHash() => r'91fb511bb962ab8e7a3d33513e89301f1cae7c53';
