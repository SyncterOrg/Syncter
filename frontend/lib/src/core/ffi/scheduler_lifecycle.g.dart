// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scheduler_lifecycle.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(schedulerLifecycle)
final schedulerLifecycleProvider = SchedulerLifecycleProvider._();

final class SchedulerLifecycleProvider
    extends
        $FunctionalProvider<
          SchedulerLifecycle,
          SchedulerLifecycle,
          SchedulerLifecycle
        >
    with $Provider<SchedulerLifecycle> {
  SchedulerLifecycleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'schedulerLifecycleProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$schedulerLifecycleHash();

  @$internal
  @override
  $ProviderElement<SchedulerLifecycle> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SchedulerLifecycle create(Ref ref) {
    return schedulerLifecycle(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SchedulerLifecycle value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SchedulerLifecycle>(value),
    );
  }
}

String _$schedulerLifecycleHash() =>
    r'8f835b447dadf3b09836b7f32febc1af477f7a6f';
