// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'storage_access_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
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
