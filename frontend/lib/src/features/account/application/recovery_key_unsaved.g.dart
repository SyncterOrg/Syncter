// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'recovery_key_unsaved.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the recovery key in use was never saved by the person: the
/// account's key when signed in, else this device's own.

@ProviderFor(recoveryKeyUnsaved)
final recoveryKeyUnsavedProvider = RecoveryKeyUnsavedProvider._();

/// Whether the recovery key in use was never saved by the person: the
/// account's key when signed in, else this device's own.

final class RecoveryKeyUnsavedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether the recovery key in use was never saved by the person: the
  /// account's key when signed in, else this device's own.
  RecoveryKeyUnsavedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'recoveryKeyUnsavedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$recoveryKeyUnsavedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return recoveryKeyUnsaved(ref);
  }
}

String _$recoveryKeyUnsavedHash() =>
    r'fd53e19d9c6f12b13df08d4f724ecdc286a7544a';
