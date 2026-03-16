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
    extends $NotifierProvider<OAuthController, AsyncValue<OAuthStep>> {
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
  Override overrideWithValue(AsyncValue<OAuthStep> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<OAuthStep>>(value),
    );
  }
}

String _$oAuthControllerHash() => r'5a3eb227adcaafc9af6126716d86f03146f0855d';

abstract class _$OAuthController extends $Notifier<AsyncValue<OAuthStep>> {
  AsyncValue<OAuthStep> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
    final ref = this.ref as $Ref<AsyncValue<OAuthStep>, AsyncValue<OAuthStep>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<OAuthStep>, AsyncValue<OAuthStep>>,
              AsyncValue<OAuthStep>,
              Object?,
              Object?
            >;
    element.handleValue(ref, created);
  }
}
