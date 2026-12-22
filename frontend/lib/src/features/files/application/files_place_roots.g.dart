// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_place_roots.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Absolute folder of each local place on this device, as the engine reports
/// it in `LocationsList` (so places added before the field existed work too).

@ProviderFor(localPlaceRoots)
final localPlaceRootsProvider = LocalPlaceRootsProvider._();

/// Absolute folder of each local place on this device, as the engine reports
/// it in `LocationsList` (so places added before the field existed work too).

final class LocalPlaceRootsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<LocalPlaceRoot>>,
          List<LocalPlaceRoot>,
          FutureOr<List<LocalPlaceRoot>>
        >
    with
        $FutureModifier<List<LocalPlaceRoot>>,
        $FutureProvider<List<LocalPlaceRoot>> {
  /// Absolute folder of each local place on this device, as the engine reports
  /// it in `LocationsList` (so places added before the field existed work too).
  LocalPlaceRootsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localPlaceRootsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localPlaceRootsHash();

  @$internal
  @override
  $FutureProviderElement<List<LocalPlaceRoot>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<LocalPlaceRoot>> create(Ref ref) {
    return localPlaceRoots(ref);
  }
}

String _$localPlaceRootsHash() => r'e8f0fb2443baff9a3224b80f06738a58eeba47e4';
