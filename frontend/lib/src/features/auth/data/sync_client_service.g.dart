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
