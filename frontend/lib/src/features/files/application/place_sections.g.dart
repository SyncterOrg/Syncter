// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'place_sections.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The places sidebar: local folders, connections, backups, sync pairs, and
/// the person's Favourites and Recent.

@ProviderFor(placeSections)
final placeSectionsProvider = PlaceSectionsProvider._();

/// The places sidebar: local folders, connections, backups, sync pairs, and
/// the person's Favourites and Recent.

final class PlaceSectionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<PlaceSection>>,
          List<PlaceSection>,
          FutureOr<List<PlaceSection>>
        >
    with
        $FutureModifier<List<PlaceSection>>,
        $FutureProvider<List<PlaceSection>> {
  /// The places sidebar: local folders, connections, backups, sync pairs, and
  /// the person's Favourites and Recent.
  PlaceSectionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'placeSectionsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$placeSectionsHash();

  @$internal
  @override
  $FutureProviderElement<List<PlaceSection>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<PlaceSection>> create(Ref ref) {
    return placeSections(ref);
  }
}

String _$placeSectionsHash() => r'48f8bfa05119c55b0ac806a43ceb2b44a86016e7';
