// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ignore_detection_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Asks the engine about a pattern before it is saved. A check that itself
/// fails does not refuse the pattern: a backup skips an unreadable one and
/// says so.

@ProviderFor(excludePatternCheck)
final excludePatternCheckProvider = ExcludePatternCheckProvider._();

/// Asks the engine about a pattern before it is saved. A check that itself
/// fails does not refuse the pattern: a backup skips an unreadable one and
/// says so.

final class ExcludePatternCheckProvider
    extends
        $FunctionalProvider<
          ExcludePatternCheck,
          ExcludePatternCheck,
          ExcludePatternCheck
        >
    with $Provider<ExcludePatternCheck> {
  /// Asks the engine about a pattern before it is saved. A check that itself
  /// fails does not refuse the pattern: a backup skips an unreadable one and
  /// says so.
  ExcludePatternCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'excludePatternCheckProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$excludePatternCheckHash();

  @$internal
  @override
  $ProviderElement<ExcludePatternCheck> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ExcludePatternCheck create(Ref ref) {
    return excludePatternCheck(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExcludePatternCheck value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExcludePatternCheck>(value),
    );
  }
}

String _$excludePatternCheckHash() =>
    r'33e7f28d54f42e9658168a69763a873ebc9f38f3';

@ProviderFor(ignoreDetectionService)
final ignoreDetectionServiceProvider = IgnoreDetectionServiceProvider._();

final class IgnoreDetectionServiceProvider
    extends
        $FunctionalProvider<
          IgnoreDetectionService,
          IgnoreDetectionService,
          IgnoreDetectionService
        >
    with $Provider<IgnoreDetectionService> {
  IgnoreDetectionServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ignoreDetectionServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ignoreDetectionServiceHash();

  @$internal
  @override
  $ProviderElement<IgnoreDetectionService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  IgnoreDetectionService create(Ref ref) {
    return ignoreDetectionService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(IgnoreDetectionService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<IgnoreDetectionService>(value),
    );
  }
}

String _$ignoreDetectionServiceHash() =>
    r'1c538cffa9a502b5f3ec00a255d9e6c2e48c0e5e';

/// Detection for one screen. Checks the top level at once, then scans
/// subfolders in the background; a deeper file turns its switch on later
/// A new folder list is a new provider, so results for an old
/// list are never written into the new state.

@ProviderFor(IgnoreDetectionController)
final ignoreDetectionControllerProvider = IgnoreDetectionControllerFamily._();

/// Detection for one screen. Checks the top level at once, then scans
/// subfolders in the background; a deeper file turns its switch on later
/// A new folder list is a new provider, so results for an old
/// list are never written into the new state.
final class IgnoreDetectionControllerProvider
    extends
        $AsyncNotifierProvider<
          IgnoreDetectionController,
          IgnoreDetectionState
        > {
  /// Detection for one screen. Checks the top level at once, then scans
  /// subfolders in the background; a deeper file turns its switch on later
  /// A new folder list is a new provider, so results for an old
  /// list are never written into the new state.
  IgnoreDetectionControllerProvider._({
    required IgnoreDetectionControllerFamily super.from,
    required IgnoreDetectionQuery super.argument,
  }) : super(
         retry: null,
         name: r'ignoreDetectionControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$ignoreDetectionControllerHash();

  @override
  String toString() {
    return r'ignoreDetectionControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  IgnoreDetectionController create() => IgnoreDetectionController();

  @override
  bool operator ==(Object other) {
    return other is IgnoreDetectionControllerProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$ignoreDetectionControllerHash() =>
    r'e9b98293cc5d00a9d3c987897d36cb657294787c';

/// Detection for one screen. Checks the top level at once, then scans
/// subfolders in the background; a deeper file turns its switch on later
/// A new folder list is a new provider, so results for an old
/// list are never written into the new state.

final class IgnoreDetectionControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          IgnoreDetectionController,
          AsyncValue<IgnoreDetectionState>,
          IgnoreDetectionState,
          FutureOr<IgnoreDetectionState>,
          IgnoreDetectionQuery
        > {
  IgnoreDetectionControllerFamily._()
    : super(
        retry: null,
        name: r'ignoreDetectionControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Detection for one screen. Checks the top level at once, then scans
  /// subfolders in the background; a deeper file turns its switch on later
  /// A new folder list is a new provider, so results for an old
  /// list are never written into the new state.

  IgnoreDetectionControllerProvider call(IgnoreDetectionQuery query) =>
      IgnoreDetectionControllerProvider._(argument: query, from: this);

  @override
  String toString() => r'ignoreDetectionControllerProvider';
}

/// Detection for one screen. Checks the top level at once, then scans
/// subfolders in the background; a deeper file turns its switch on later
/// A new folder list is a new provider, so results for an old
/// list are never written into the new state.

abstract class _$IgnoreDetectionController
    extends $AsyncNotifier<IgnoreDetectionState> {
  late final _$args = ref.$arg as IgnoreDetectionQuery;
  IgnoreDetectionQuery get query => _$args;

  FutureOr<IgnoreDetectionState> build(IgnoreDetectionQuery query);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<IgnoreDetectionState>, IgnoreDetectionState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<IgnoreDetectionState>,
                IgnoreDetectionState
              >,
              AsyncValue<IgnoreDetectionState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
