// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connect_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ConnectController)
final connectControllerProvider = ConnectControllerProvider._();

final class ConnectControllerProvider
    extends
        $NotifierProvider<ConnectController, AsyncValue<ConnectProgressState>> {
  ConnectControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectControllerHash();

  @$internal
  @override
  ConnectController create() => ConnectController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<ConnectProgressState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<ConnectProgressState>>(
        value,
      ),
    );
  }
}

String _$connectControllerHash() => r'fcf6aefe7706110b671bab7955bb0b3f4282ec34';

abstract class _$ConnectController
    extends $Notifier<AsyncValue<ConnectProgressState>> {
  AsyncValue<ConnectProgressState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<ConnectProgressState>,
              AsyncValue<ConnectProgressState>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<ConnectProgressState>,
                AsyncValue<ConnectProgressState>
              >,
              AsyncValue<ConnectProgressState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
