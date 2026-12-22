// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'scheduler_state_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(schedulerPollConfig)
final schedulerPollConfigProvider = SchedulerPollConfigProvider._();

final class SchedulerPollConfigProvider
    extends
        $FunctionalProvider<
          SchedulerPollConfig,
          SchedulerPollConfig,
          SchedulerPollConfig
        >
    with $Provider<SchedulerPollConfig> {
  SchedulerPollConfigProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'schedulerPollConfigProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$schedulerPollConfigHash();

  @$internal
  @override
  $ProviderElement<SchedulerPollConfig> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SchedulerPollConfig create(Ref ref) {
    return schedulerPollConfig(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SchedulerPollConfig value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SchedulerPollConfig>(value),
    );
  }
}

String _$schedulerPollConfigHash() =>
    r'a038f819238a44c8195c12ef66240b22da5c0d33';

/// Polls the Go scheduler snapshot for the menu and Activity.

@ProviderFor(SchedulerStateController)
final schedulerStateControllerProvider = SchedulerStateControllerProvider._();

/// Polls the Go scheduler snapshot for the menu and Activity.
final class SchedulerStateControllerProvider
    extends $NotifierProvider<SchedulerStateController, SchedulerState> {
  /// Polls the Go scheduler snapshot for the menu and Activity.
  SchedulerStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'schedulerStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$schedulerStateControllerHash();

  @$internal
  @override
  SchedulerStateController create() => SchedulerStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SchedulerState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SchedulerState>(value),
    );
  }
}

String _$schedulerStateControllerHash() =>
    r'968e6e7022664c7c0fad9cf30208bbae71af3061';

/// Polls the Go scheduler snapshot for the menu and Activity.

abstract class _$SchedulerStateController extends $Notifier<SchedulerState> {
  SchedulerState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SchedulerState, SchedulerState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SchedulerState, SchedulerState>,
              SchedulerState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
