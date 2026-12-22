// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'device_name_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The platform lookup (computer sharing/host names, Android device name or
/// model, iOS device name); tests override it with fakes.

@ProviderFor(deviceNameLookup)
final deviceNameLookupProvider = DeviceNameLookupProvider._();

/// The platform lookup (computer sharing/host names, Android device name or
/// model, iOS device name); tests override it with fakes.

final class DeviceNameLookupProvider
    extends
        $FunctionalProvider<
          DeviceNameLookup,
          DeviceNameLookup,
          DeviceNameLookup
        >
    with $Provider<DeviceNameLookup> {
  /// The platform lookup (computer sharing/host names, Android device name or
  /// model, iOS device name); tests override it with fakes.
  DeviceNameLookupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceNameLookupProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceNameLookupHash();

  @$internal
  @override
  $ProviderElement<DeviceNameLookup> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DeviceNameLookup create(Ref ref) {
    return deviceNameLookup(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DeviceNameLookup value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DeviceNameLookup>(value),
    );
  }
}

String _$deviceNameLookupHash() => r'd49295958dbfba70634de2b3d967237d7cbd7857';

/// The friendly device name for the empty Backup card and the phone's own
/// backup row. Loaded once per launch; it shows [fallbackDeviceName] while it
/// loads or fails.

@ProviderFor(deviceName)
final deviceNameProvider = DeviceNameProvider._();

/// The friendly device name for the empty Backup card and the phone's own
/// backup row. Loaded once per launch; it shows [fallbackDeviceName] while it
/// loads or fails.

final class DeviceNameProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// The friendly device name for the empty Backup card and the phone's own
  /// backup row. Loaded once per launch; it shows [fallbackDeviceName] while it
  /// loads or fails.
  DeviceNameProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceNameProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceNameHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return deviceName(ref);
  }
}

String _$deviceNameHash() => r'5eb13ee9683ec4762ce1955a600b489cd17a33ea';
