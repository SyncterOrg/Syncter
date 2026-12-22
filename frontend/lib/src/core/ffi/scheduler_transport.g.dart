// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scheduler_transport.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(schedulerTransport)
final schedulerTransportProvider = SchedulerTransportProvider._();

final class SchedulerTransportProvider
    extends
        $FunctionalProvider<
          SchedulerTransport,
          SchedulerTransport,
          SchedulerTransport
        >
    with $Provider<SchedulerTransport> {
  SchedulerTransportProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'schedulerTransportProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$schedulerTransportHash();

  @$internal
  @override
  $ProviderElement<SchedulerTransport> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SchedulerTransport create(Ref ref) {
    return schedulerTransport(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SchedulerTransport value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SchedulerTransport>(value),
    );
  }
}

String _$schedulerTransportHash() =>
    r'82fd1afb4b39621c223d3ee2ab8c5d89141873a4';
