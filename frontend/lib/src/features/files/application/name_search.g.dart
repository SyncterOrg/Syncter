// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'name_search.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Names that match [query] across the indexed places. Throws
/// [LocationsException] when the index is off.

@ProviderFor(nameSearch)
final nameSearchProvider = NameSearchFamily._();

/// Names that match [query] across the indexed places. Throws
/// [LocationsException] when the index is off.

final class NameSearchProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<SearchHit>>,
          List<SearchHit>,
          FutureOr<List<SearchHit>>
        >
    with $FutureModifier<List<SearchHit>>, $FutureProvider<List<SearchHit>> {
  /// Names that match [query] across the indexed places. Throws
  /// [LocationsException] when the index is off.
  NameSearchProvider._({
    required NameSearchFamily super.from,
    required String super.argument,
  }) : super(
         retry: _noRetry,
         name: r'nameSearchProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$nameSearchHash();

  @override
  String toString() {
    return r'nameSearchProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<SearchHit>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<SearchHit>> create(Ref ref) {
    final argument = this.argument as String;
    return nameSearch(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is NameSearchProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$nameSearchHash() => r'200b27a7231b1dd0b1fab8c8230e18b75905e7dd';

/// Names that match [query] across the indexed places. Throws
/// [LocationsException] when the index is off.

final class NameSearchFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<SearchHit>>, String> {
  NameSearchFamily._()
    : super(
        retry: _noRetry,
        name: r'nameSearchProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Names that match [query] across the indexed places. Throws
  /// [LocationsException] when the index is off.

  NameSearchProvider call(String query) =>
      NameSearchProvider._(argument: query, from: this);

  @override
  String toString() => r'nameSearchProvider';
}

/// Every place that may join the name index, with its toggle.

@ProviderFor(indexedPlaces)
final indexedPlacesProvider = IndexedPlacesProvider._();

/// Every place that may join the name index, with its toggle.

final class IndexedPlacesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<IndexedPlace>>,
          List<IndexedPlace>,
          FutureOr<List<IndexedPlace>>
        >
    with
        $FutureModifier<List<IndexedPlace>>,
        $FutureProvider<List<IndexedPlace>> {
  /// Every place that may join the name index, with its toggle.
  IndexedPlacesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'indexedPlacesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$indexedPlacesHash();

  @$internal
  @override
  $FutureProviderElement<List<IndexedPlace>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<IndexedPlace>> create(Ref ref) {
    return indexedPlaces(ref);
  }
}

String _$indexedPlacesHash() => r'5532111c8f2f597d2883008b1e3da2f4b7dbb922';

/// The places whose names are being read now, each with the request that reads
/// it. A large storage takes minutes, so a read goes on when its page closes.

@ProviderFor(IndexBuilds)
final indexBuildsProvider = IndexBuildsProvider._();

/// The places whose names are being read now, each with the request that reads
/// it. A large storage takes minutes, so a read goes on when its page closes.
final class IndexBuildsProvider
    extends $NotifierProvider<IndexBuilds, Map<String, String>> {
  /// The places whose names are being read now, each with the request that reads
  /// it. A large storage takes minutes, so a read goes on when its page closes.
  IndexBuildsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'indexBuildsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$indexBuildsHash();

  @$internal
  @override
  IndexBuilds create() => IndexBuilds();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$indexBuildsHash() => r'ce86966a62a90915240715e8bdccadc08ee0855f';

/// The places whose names are being read now, each with the request that reads
/// it. A large storage takes minutes, so a read goes on when its page closes.

abstract class _$IndexBuilds extends $Notifier<Map<String, String>> {
  Map<String, String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, String>, Map<String, String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, String>, Map<String, String>>,
              Map<String, String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The connections and backups that the search index settings list. Local
/// folders are left out: the OS search covers them.

@ProviderFor(indexSettingsRows)
final indexSettingsRowsProvider = IndexSettingsRowsProvider._();

/// The connections and backups that the search index settings list. Local
/// folders are left out: the OS search covers them.

final class IndexSettingsRowsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<IndexRow>>,
          List<IndexRow>,
          FutureOr<List<IndexRow>>
        >
    with $FutureModifier<List<IndexRow>>, $FutureProvider<List<IndexRow>> {
  /// The connections and backups that the search index settings list. Local
  /// folders are left out: the OS search covers them.
  IndexSettingsRowsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'indexSettingsRowsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$indexSettingsRowsHash();

  @$internal
  @override
  $FutureProviderElement<List<IndexRow>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<IndexRow>> create(Ref ref) {
    return indexSettingsRows(ref);
  }
}

String _$indexSettingsRowsHash() => r'cdfb5924e70e6bc88ab2fa30952060b8d70f1bd5';
