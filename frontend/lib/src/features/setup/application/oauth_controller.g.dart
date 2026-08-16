// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'oauth_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(OAuthController)
const oAuthControllerProvider = OAuthControllerProvider._();

final class OAuthControllerProvider
    extends $NotifierProvider<OAuthController, AsyncValue<OAuthProgressState>> {
  const OAuthControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'oAuthControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$oAuthControllerHash();

  @$internal
  @override
  OAuthController create() => OAuthController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<OAuthProgressState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<OAuthProgressState>>(
        value,
      ),
    );
  }
}

String _$oAuthControllerHash() => r'cb71addc216f3219a1d111e2baf8b0bb588dac6e';

abstract class _$OAuthController
    extends $Notifier<AsyncValue<OAuthProgressState>> {
  AsyncValue<OAuthProgressState> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
    final ref =
        this.ref
            as $Ref<
              AsyncValue<OAuthProgressState>,
              AsyncValue<OAuthProgressState>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<OAuthProgressState>,
                AsyncValue<OAuthProgressState>
              >,
              AsyncValue<OAuthProgressState>,
              Object?,
              Object?
            >;
    element.handleValue(ref, created);
  }
}
