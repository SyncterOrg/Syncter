// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_sync_metadata_sync_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(folderSyncMetadataSyncService)
final folderSyncMetadataSyncServiceProvider =
    FolderSyncMetadataSyncServiceProvider._();

final class FolderSyncMetadataSyncServiceProvider
    extends
        $FunctionalProvider<
          FolderSyncMetadataSyncService,
          FolderSyncMetadataSyncService,
          FolderSyncMetadataSyncService
        >
    with $Provider<FolderSyncMetadataSyncService> {
  FolderSyncMetadataSyncServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderSyncMetadataSyncServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderSyncMetadataSyncServiceHash();

  @$internal
  @override
  $ProviderElement<FolderSyncMetadataSyncService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  FolderSyncMetadataSyncService create(Ref ref) {
    return folderSyncMetadataSyncService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FolderSyncMetadataSyncService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FolderSyncMetadataSyncService>(
        value,
      ),
    );
  }
}

String _$folderSyncMetadataSyncServiceHash() =>
    r'bac7ae1af0e56b15b6b2f7aca884cf4099876282';
