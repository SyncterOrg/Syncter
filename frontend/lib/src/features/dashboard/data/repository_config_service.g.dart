// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository_config_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(repositoryConfigService)
final repositoryConfigServiceProvider = RepositoryConfigServiceProvider._();

final class RepositoryConfigServiceProvider
    extends
        $FunctionalProvider<
          RepositoryConfigService,
          RepositoryConfigService,
          RepositoryConfigService
        >
    with $Provider<RepositoryConfigService> {
  RepositoryConfigServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'repositoryConfigServiceProvider',
        isAutoDispose: false,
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
    r'0e9d82457ccea5c1b2d1703dd9062eb6f173a02e';
