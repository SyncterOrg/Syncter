// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_client_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(syncClientService)
const syncClientServiceProvider = SyncClientServiceProvider._();

final class SyncClientServiceProvider
    extends
        $FunctionalProvider<
          SyncClientService,
          SyncClientService,
          SyncClientService
        >
    with $Provider<SyncClientService> {
  const SyncClientServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'syncClientServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$syncClientServiceHash();

  @$internal
  @override
  $ProviderElement<SyncClientService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SyncClientService create(Ref ref) {
    return syncClientService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SyncClientService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SyncClientService>(value),
    );
  }
}

String _$syncClientServiceHash() => r'178f5974c92007100daaad7310ace67cf6b67dc4';

@ProviderFor(syncServerUrl)
const syncServerUrlProvider = SyncServerUrlProvider._();

final class SyncServerUrlProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  const SyncServerUrlProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'syncServerUrlProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$syncServerUrlHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return syncServerUrl(ref);
  }
}

String _$syncServerUrlHash() => r'915309d00ce46846f3a620c09ec7edd22b9014a8';
