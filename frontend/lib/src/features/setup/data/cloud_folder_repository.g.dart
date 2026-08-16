// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cloud_folder_repository.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(cloudFolderHttpClient)
const cloudFolderHttpClientProvider = CloudFolderHttpClientProvider._();

final class CloudFolderHttpClientProvider
    extends $FunctionalProvider<http.Client, http.Client, http.Client>
    with $Provider<http.Client> {
  const CloudFolderHttpClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'cloudFolderHttpClientProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$cloudFolderHttpClientHash();

  @$internal
  @override
  $ProviderElement<http.Client> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  http.Client create(Ref ref) {
    return cloudFolderHttpClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(http.Client value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<http.Client>(value),
    );
  }
}

String _$cloudFolderHttpClientHash() =>
    r'896dcad85e7a636f6356a1b25ba74220718aa458';

@ProviderFor(cloudFolderRepository)
const cloudFolderRepositoryProvider = CloudFolderRepositoryFamily._();

final class CloudFolderRepositoryProvider
    extends
        $FunctionalProvider<
          CloudFolderRepository,
          CloudFolderRepository,
          CloudFolderRepository
        >
    with $Provider<CloudFolderRepository> {
  const CloudFolderRepositoryProvider._({
    required CloudFolderRepositoryFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'cloudFolderRepositoryProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$cloudFolderRepositoryHash();

  @override
  String toString() {
    return r'cloudFolderRepositoryProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<CloudFolderRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  CloudFolderRepository create(Ref ref) {
    final argument = this.argument as String;
    return cloudFolderRepository(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CloudFolderRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CloudFolderRepository>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CloudFolderRepositoryProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$cloudFolderRepositoryHash() =>
    r'e9d031133f4b31b09f881dfc3fbe934604fcb81f';

final class CloudFolderRepositoryFamily extends $Family
    with $FunctionalFamilyOverride<CloudFolderRepository, String> {
  const CloudFolderRepositoryFamily._()
    : super(
        retry: null,
        name: r'cloudFolderRepositoryProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  CloudFolderRepositoryProvider call(String provider) =>
      CloudFolderRepositoryProvider._(argument: provider, from: this);

  @override
  String toString() => r'cloudFolderRepositoryProvider';
}
