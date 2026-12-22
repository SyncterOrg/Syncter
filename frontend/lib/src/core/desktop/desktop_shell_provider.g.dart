// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'desktop_shell_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(desktopPreferencesStore)
final desktopPreferencesStoreProvider = DesktopPreferencesStoreProvider._();

final class DesktopPreferencesStoreProvider
    extends
        $FunctionalProvider<
          DesktopPreferencesStore,
          DesktopPreferencesStore,
          DesktopPreferencesStore
        >
    with $Provider<DesktopPreferencesStore> {
  DesktopPreferencesStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopPreferencesStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopPreferencesStoreHash();

  @$internal
  @override
  $ProviderElement<DesktopPreferencesStore> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DesktopPreferencesStore create(Ref ref) {
    return desktopPreferencesStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DesktopPreferencesStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DesktopPreferencesStore>(value),
    );
  }
}

String _$desktopPreferencesStoreHash() =>
    r'1cf5981624b634a440b2e3df3d3911ccd5ff65c1';

/// The desktop lifecycle, tray and login item. On web and mobile every port is
/// a no-op, so callers need no platform checks.

@ProviderFor(desktopShell)
final desktopShellProvider = DesktopShellProvider._();

/// The desktop lifecycle, tray and login item. On web and mobile every port is
/// a no-op, so callers need no platform checks.

final class DesktopShellProvider
    extends $FunctionalProvider<DesktopShell, DesktopShell, DesktopShell>
    with $Provider<DesktopShell> {
  /// The desktop lifecycle, tray and login item. On web and mobile every port is
  /// a no-op, so callers need no platform checks.
  DesktopShellProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopShellProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopShellHash();

  @$internal
  @override
  $ProviderElement<DesktopShell> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DesktopShell create(Ref ref) {
    return desktopShell(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DesktopShell value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DesktopShell>(value),
    );
  }
}

String _$desktopShellHash() => r'af9afcb37bc4ad6c2be51eb3ab62257f48f35a61';
