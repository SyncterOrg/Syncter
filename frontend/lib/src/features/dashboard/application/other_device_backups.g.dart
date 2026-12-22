// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'other_device_backups.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Backups of other devices on this account, from the key store.

@ProviderFor(otherDeviceBackups)
final otherDeviceBackupsProvider = OtherDeviceBackupsProvider._();

/// Backups of other devices on this account, from the key store.

final class OtherDeviceBackupsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<OtherDeviceBackup>>,
          List<OtherDeviceBackup>,
          FutureOr<List<OtherDeviceBackup>>
        >
    with
        $FutureModifier<List<OtherDeviceBackup>>,
        $FutureProvider<List<OtherDeviceBackup>> {
  /// Backups of other devices on this account, from the key store.
  OtherDeviceBackupsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'otherDeviceBackupsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$otherDeviceBackupsHash();

  @$internal
  @override
  $FutureProviderElement<List<OtherDeviceBackup>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<OtherDeviceBackup>> create(Ref ref) {
    return otherDeviceBackups(ref);
  }
}

String _$otherDeviceBackupsHash() =>
    r'a690b8fde294eb1b754a2525ac542cdf3810dd53';
