// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_permissions_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Status for every saved folder bookmark, keyed by stored path.

@ProviderFor(FolderPermissionsController)
final folderPermissionsControllerProvider =
    FolderPermissionsControllerProvider._();

/// Status for every saved folder bookmark, keyed by stored path.
final class FolderPermissionsControllerProvider
    extends
        $AsyncNotifierProvider<
          FolderPermissionsController,
          Map<String, FolderAccessStatus>
        > {
  /// Status for every saved folder bookmark, keyed by stored path.
  FolderPermissionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderPermissionsControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderPermissionsControllerHash();

  @$internal
  @override
  FolderPermissionsController create() => FolderPermissionsController();
}

String _$folderPermissionsControllerHash() =>
    r'03cf3d654be4c3326a633a93599a057bcf5fd03f';

/// Status for every saved folder bookmark, keyed by stored path.

abstract class _$FolderPermissionsController
    extends $AsyncNotifier<Map<String, FolderAccessStatus>> {
  FutureOr<Map<String, FolderAccessStatus>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<Map<String, FolderAccessStatus>>,
              Map<String, FolderAccessStatus>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<Map<String, FolderAccessStatus>>,
                Map<String, FolderAccessStatus>
              >,
              AsyncValue<Map<String, FolderAccessStatus>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Current status for one saved folder, following the map controller.

@ProviderFor(folderAccessStatus)
final folderAccessStatusProvider = FolderAccessStatusFamily._();

/// Current status for one saved folder, following the map controller.

final class FolderAccessStatusProvider
    extends
        $FunctionalProvider<
          AsyncValue<FolderAccessStatus>,
          FolderAccessStatus,
          FutureOr<FolderAccessStatus>
        >
    with
        $FutureModifier<FolderAccessStatus>,
        $FutureProvider<FolderAccessStatus> {
  /// Current status for one saved folder, following the map controller.
  FolderAccessStatusProvider._({
    required FolderAccessStatusFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'folderAccessStatusProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$folderAccessStatusHash();

  @override
  String toString() {
    return r'folderAccessStatusProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<FolderAccessStatus> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<FolderAccessStatus> create(Ref ref) {
    final argument = this.argument as String;
    return folderAccessStatus(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is FolderAccessStatusProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$folderAccessStatusHash() =>
    r'8464963ec91a8356a7b3ec79a6f28e4434c627ad';

/// Current status for one saved folder, following the map controller.

final class FolderAccessStatusFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<FolderAccessStatus>, String> {
  FolderAccessStatusFamily._()
    : super(
        retry: null,
        name: r'folderAccessStatusProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Current status for one saved folder, following the map controller.

  FolderAccessStatusProvider call(String path) =>
      FolderAccessStatusProvider._(argument: path, from: this);

  @override
  String toString() => r'folderAccessStatusProvider';
}

/// iCloud placeholder downloads before a backup on iOS.

@ProviderFor(IcloudDownloadController)
final icloudDownloadControllerProvider = IcloudDownloadControllerProvider._();

/// iCloud placeholder downloads before a backup on iOS.
final class IcloudDownloadControllerProvider
    extends $NotifierProvider<IcloudDownloadController, IcloudDownloadState> {
  /// iCloud placeholder downloads before a backup on iOS.
  IcloudDownloadControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'icloudDownloadControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$icloudDownloadControllerHash();

  @$internal
  @override
  IcloudDownloadController create() => IcloudDownloadController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IcloudDownloadState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IcloudDownloadState>(value),
    );
  }
}

String _$icloudDownloadControllerHash() =>
    r'd6684a8d19d20ce1e2a2fafca10a1114b8c4dac7';

/// iCloud placeholder downloads before a backup on iOS.

abstract class _$IcloudDownloadController
    extends $Notifier<IcloudDownloadState> {
  IcloudDownloadState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<IcloudDownloadState, IcloudDownloadState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<IcloudDownloadState, IcloudDownloadState>,
              IcloudDownloadState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
