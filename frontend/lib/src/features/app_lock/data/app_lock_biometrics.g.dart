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
        isAutoDispose: false,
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

String _$appLockBiometricsHash() => r'94a544cfcedb673e402d28208c772dce343c3963';
