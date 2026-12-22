// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_sync_scheduler.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(folderSyncScheduler)
final folderSyncSchedulerProvider = FolderSyncSchedulerProvider._();

final class FolderSyncSchedulerProvider
    extends
        $FunctionalProvider<
          FolderSyncScheduler,
          FolderSyncScheduler,
          FolderSyncScheduler
        >
    with $Provider<FolderSyncScheduler> {
  FolderSyncSchedulerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderSyncSchedulerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderSyncSchedulerHash();

  @$internal
  @override
  $ProviderElement<FolderSyncScheduler> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  FolderSyncScheduler create(Ref ref) {
    return folderSyncScheduler(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FolderSyncScheduler value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FolderSyncScheduler>(value),
    );
  }
}

String _$folderSyncSchedulerHash() =>
    r'60efd8018cde96f7adb138aedf1bd5fdf048fe2e';
