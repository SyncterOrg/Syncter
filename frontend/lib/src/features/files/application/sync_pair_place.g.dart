// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_pair_place.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The sync pair behind a sync pair place, or null when it is gone.

@ProviderFor(syncPairPlace)
final syncPairPlaceProvider = SyncPairPlaceFamily._();

/// The sync pair behind a sync pair place, or null when it is gone.

final class SyncPairPlaceProvider
    extends
        $FunctionalProvider<
          AsyncValue<SyncPair?>,
          SyncPair?,
          FutureOr<SyncPair?>
        >
    with $FutureModifier<SyncPair?>, $FutureProvider<SyncPair?> {
  /// The sync pair behind a sync pair place, or null when it is gone.
  SyncPairPlaceProvider._({
    required SyncPairPlaceFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'syncPairPlaceProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$syncPairPlaceHash();

  @override
  String toString() {
    return r'syncPairPlaceProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<SyncPair?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<SyncPair?> create(Ref ref) {
    final argument = this.argument as String;
    return syncPairPlace(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is SyncPairPlaceProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$syncPairPlaceHash() => r'feef39d26e8e07f2f45e06eb64c25e7474dd7682';

/// The sync pair behind a sync pair place, or null when it is gone.

final class SyncPairPlaceFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<SyncPair?>, String> {
  SyncPairPlaceFamily._()
    : super(
        retry: null,
        name: r'syncPairPlaceProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The sync pair behind a sync pair place, or null when it is gone.

  SyncPairPlaceProvider call(String pairId) =>
      SyncPairPlaceProvider._(argument: pairId, from: this);

  @override
  String toString() => r'syncPairPlaceProvider';
}

/// When the pair's latest run finished, or null when it has not finished.

@ProviderFor(syncPairLastSynced)
final syncPairLastSyncedProvider = SyncPairLastSyncedFamily._();

/// When the pair's latest run finished, or null when it has not finished.

final class SyncPairLastSyncedProvider
    extends
        $FunctionalProvider<
          AsyncValue<DateTime?>,
          DateTime?,
          FutureOr<DateTime?>
        >
    with $FutureModifier<DateTime?>, $FutureProvider<DateTime?> {
  /// When the pair's latest run finished, or null when it has not finished.
  SyncPairLastSyncedProvider._({
    required SyncPairLastSyncedFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'syncPairLastSyncedProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$syncPairLastSyncedHash();

  @override
  String toString() {
    return r'syncPairLastSyncedProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<DateTime?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<DateTime?> create(Ref ref) {
    final argument = this.argument as String;
    return syncPairLastSynced(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is SyncPairLastSyncedProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$syncPairLastSyncedHash() =>
    r'2bcced576629459067655506f155edecbd8bc972';

/// When the pair's latest run finished, or null when it has not finished.

final class SyncPairLastSyncedFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<DateTime?>, String> {
  SyncPairLastSyncedFamily._()
    : super(
        retry: null,
        name: r'syncPairLastSyncedProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// When the pair's latest run finished, or null when it has not finished.

  SyncPairLastSyncedProvider call(String pairId) =>
      SyncPairLastSyncedProvider._(argument: pairId, from: this);

  @override
  String toString() => r'syncPairLastSyncedProvider';
}
