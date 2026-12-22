// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_lock_biometrics.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(appLockBiometrics)
final appLockBiometricsProvider = AppLockBiometricsProvider._();

final class AppLockBiometricsProvider
    extends
        $FunctionalProvider<
          AppLockBiometrics,
          AppLockBiometrics,
          AppLockBiometrics
        >
    with $Provider<AppLockBiometrics> {
  AppLockBiometricsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appLockBiometricsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appLockBiometricsHash();

  @$internal
  @override
  $ProviderElement<AppLockBiometrics> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  AppLockBiometrics create(Ref ref) {
    return appLockBiometrics(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppLockBiometrics value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppLockBiometrics>(value),
    );
  }
}

String _$appLockBiometricsHash() => r'ad9c934b59a31db169d7e28fd49df9523cb79c0c';
