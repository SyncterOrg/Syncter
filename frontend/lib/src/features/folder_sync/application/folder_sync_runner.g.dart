// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_sync_runner.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(folderSyncRunner)
final folderSyncRunnerProvider = FolderSyncRunnerProvider._();

final class FolderSyncRunnerProvider
    extends
        $FunctionalProvider<
          FolderSyncRunner,
          FolderSyncRunner,
          FolderSyncRunner
        >
    with $Provider<FolderSyncRunner> {
  FolderSyncRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderSyncRunnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderSyncRunnerHash();

  @$internal
  @override
  $ProviderElement<FolderSyncRunner> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FolderSyncRunner create(Ref ref) {
    return folderSyncRunner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FolderSyncRunner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FolderSyncRunner>(value),
    );
  }
}

String _$folderSyncRunnerHash() => r'd648de5d1249043ce4ea46f8dfe36dbc357e8cb2';
