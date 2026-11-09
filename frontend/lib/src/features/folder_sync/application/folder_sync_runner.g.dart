// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folder_sync_runner.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(syncPairService)
final syncPairServiceProvider = SyncPairServiceProvider._();

final class SyncPairServiceProvider
    extends
        $FunctionalProvider<SyncPairService, SyncPairService, SyncPairService>
    with $Provider<SyncPairService> {
  SyncPairServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'syncPairServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$syncPairServiceHash();

  @$internal
  @override
  $ProviderElement<SyncPairService> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SyncPairService create(Ref ref) {
    return syncPairService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SyncPairService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SyncPairService>(value),
    );
  }
}

String _$syncPairServiceHash() => r'8cf86a941b044cc024fc93de911ef9f6254d2f82';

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

String _$folderSyncRunnerHash() => r'dc8ea3b659ea13b6c6deab0f453307c031ca17ee';
