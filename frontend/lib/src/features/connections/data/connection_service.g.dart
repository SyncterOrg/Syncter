// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connection_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(connectionService)
final connectionServiceProvider = ConnectionServiceProvider._();

final class ConnectionServiceProvider
    extends
        $FunctionalProvider<
          ConnectionService,
          ConnectionService,
          ConnectionService
        >
    with $Provider<ConnectionService> {
  ConnectionServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectionServiceHash();

  @$internal
  @override
  $ProviderElement<ConnectionService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ConnectionService create(Ref ref) {
    return connectionService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectionService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectionService>(value),
    );
  }
}

String _$connectionServiceHash() => r'2189e5337c8dd5fde8cfc8bf186a632c79be949c';
