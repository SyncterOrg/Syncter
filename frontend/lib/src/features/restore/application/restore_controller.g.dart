// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'restore_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(RestoreController)
const restoreControllerProvider = RestoreControllerProvider._();

final class RestoreControllerProvider
    extends $AsyncNotifierProvider<RestoreController, void> {
  const RestoreControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'restoreControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$restoreControllerHash();

  @$internal
  @override
  RestoreController create() => RestoreController();
}

String _$restoreControllerHash() => r'b023173efad7233adf2886f79205afa7ce2b8f63';

abstract class _$RestoreController extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  void runBuild() {
    build();
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    element.handleValue(ref, null);
  }
}

@ProviderFor(availableSnapshots)
const availableSnapshotsProvider = AvailableSnapshotsProvider._();

final class AvailableSnapshotsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>>,
          List<String>,
          FutureOr<List<String>>
        >
    with $FutureModifier<List<String>>, $FutureProvider<List<String>> {
  const AvailableSnapshotsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'availableSnapshotsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$availableSnapshotsHash();

  @$internal
  @override
  $FutureProviderElement<List<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<String>> create(Ref ref) {
    return availableSnapshots(ref);
  }
}

String _$availableSnapshotsHash() =>
    r'e3a1e0a1c863f121c72c457153d413a7d0c7df9a';
