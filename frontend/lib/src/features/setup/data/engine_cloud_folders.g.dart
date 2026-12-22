// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'engine_cloud_folders.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(engineCloudFolders)
final engineCloudFoldersProvider = EngineCloudFoldersProvider._();

final class EngineCloudFoldersProvider
    extends
        $FunctionalProvider<
          EngineCloudFolders,
          EngineCloudFolders,
          EngineCloudFolders
        >
    with $Provider<EngineCloudFolders> {
  EngineCloudFoldersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'engineCloudFoldersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$engineCloudFoldersHash();

  @$internal
  @override
  $ProviderElement<EngineCloudFolders> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  EngineCloudFolders create(Ref ref) {
    return engineCloudFolders(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(EngineCloudFolders value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<EngineCloudFolders>(value),
    );
  }
}

String _$engineCloudFoldersHash() =>
    r'696b58033d12165813d5c45effb7a6b246897727';
