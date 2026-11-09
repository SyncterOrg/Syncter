// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_pair_service.dart';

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
