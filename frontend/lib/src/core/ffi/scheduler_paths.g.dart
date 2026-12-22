// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scheduler_paths.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(schedulerPathsResolver)
final schedulerPathsResolverProvider = SchedulerPathsResolverProvider._();

final class SchedulerPathsResolverProvider
    extends
        $FunctionalProvider<
          SchedulerPathsResolver,
          SchedulerPathsResolver,
          SchedulerPathsResolver
        >
    with $Provider<SchedulerPathsResolver> {
  SchedulerPathsResolverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'schedulerPathsResolverProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$schedulerPathsResolverHash();

  @$internal
  @override
  $ProviderElement<SchedulerPathsResolver> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SchedulerPathsResolver create(Ref ref) {
    return schedulerPathsResolver(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SchedulerPathsResolver value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SchedulerPathsResolver>(value),
    );
  }
}

String _$schedulerPathsResolverHash() =>
    r'09922ec070a6a33f3d54b1cc7183b46ce70e874d';
