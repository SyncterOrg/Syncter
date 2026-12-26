// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'storage_access_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether Android stops Syncter when nobody opened it for some months. Read
/// again when the app comes back from Android's settings.

@ProviderFor(pausedWhenUnused)
final pausedWhenUnusedProvider = PausedWhenUnusedProvider._();

/// Whether Android stops Syncter when nobody opened it for some months. Read
/// again when the app comes back from Android's settings.

final class PausedWhenUnusedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether Android stops Syncter when nobody opened it for some months. Read
  /// again when the app comes back from Android's settings.
  PausedWhenUnusedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pausedWhenUnusedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pausedWhenUnusedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return pausedWhenUnused(ref);
  }
}

String _$pausedWhenUnusedHash() => r'b32f349a5a68075c539daade17a99bfa79d9a2a2';

/// Android shared-storage access state. Refreshes itself when the app comes
/// back from the All files access page or Android Settings.

@ProviderFor(StorageAccessController)
final storageAccessControllerProvider = StorageAccessControllerProvider._();

/// Android shared-storage access state. Refreshes itself when the app comes
/// back from the All files access page or Android Settings.
final class StorageAccessControllerProvider
    extends
        $AsyncNotifierProvider<StorageAccessController, StorageAccessStatus> {
  /// Android shared-storage access state. Refreshes itself when the app comes
  /// back from the All files access page or Android Settings.
  StorageAccessControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'storageAccessControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$storageAccessControllerHash();

  @$internal
  @override
  StorageAccessController create() => StorageAccessController();
}

String _$storageAccessControllerHash() =>
    r'36116bc8b7817114b8306d97dc15585e560039ca';

/// Android shared-storage access state. Refreshes itself when the app comes
/// back from the All files access page or Android Settings.

abstract class _$StorageAccessController
    extends $AsyncNotifier<StorageAccessStatus> {
  FutureOr<StorageAccessStatus> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<StorageAccessStatus>, StorageAccessStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<StorageAccessStatus>, StorageAccessStatus>,
              AsyncValue<StorageAccessStatus>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
