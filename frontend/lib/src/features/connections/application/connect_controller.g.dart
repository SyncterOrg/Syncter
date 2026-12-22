// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connect_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Connects a new storage, or signs a backup in to its storage again when a
/// call names the backup to `reconnect`.

@ProviderFor(ConnectController)
final connectControllerProvider = ConnectControllerProvider._();

/// Connects a new storage, or signs a backup in to its storage again when a
/// call names the backup to `reconnect`.
final class ConnectControllerProvider
    extends
        $NotifierProvider<ConnectController, AsyncValue<ConnectProgressState>> {
  /// Connects a new storage, or signs a backup in to its storage again when a
  /// call names the backup to `reconnect`.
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

String _$connectControllerHash() => r'795093bdc5886d04c1b6178afa50c55309e41b55';

/// Connects a new storage, or signs a backup in to its storage again when a
/// call names the backup to `reconnect`.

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
