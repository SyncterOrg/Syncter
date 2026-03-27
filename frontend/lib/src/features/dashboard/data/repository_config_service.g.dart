// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository_config_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(repositoryConfigService)
const repositoryConfigServiceProvider = RepositoryConfigServiceProvider._();

final class RepositoryConfigServiceProvider
    extends
        $FunctionalProvider<
          RepositoryConfigService,
          RepositoryConfigService,
          RepositoryConfigService
        >
    with $Provider<RepositoryConfigService> {
  const RepositoryConfigServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'repositoryConfigServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$repositoryConfigServiceHash();

  @$internal
  @override
  $ProviderElement<RepositoryConfigService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  RepositoryConfigService create(Ref ref) {
    return repositoryConfigService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RepositoryConfigService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RepositoryConfigService>(value),
    );
  }
}

String _$repositoryConfigServiceHash() =>
    r'b5df32fa2d747c7cf5408604e667c2b32661009a';
