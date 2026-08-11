// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connect_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ConnectController)
const connectControllerProvider = ConnectControllerProvider._();

final class ConnectControllerProvider
    extends
        $NotifierProvider<ConnectController, AsyncValue<ConnectProgressState>> {
  const ConnectControllerProvider._()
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

String _$connectControllerHash() => r'67d673c5e238015b3e8b2a30a2dc4c5a2629c2bd';

abstract class _$ConnectController
    extends $Notifier<AsyncValue<ConnectProgressState>> {
  AsyncValue<ConnectProgressState> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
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
    element.handleValue(ref, created);
  }
}
