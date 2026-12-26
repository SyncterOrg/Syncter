// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'keep_running.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(keepRunning)
final keepRunningProvider = KeepRunningProvider._();

final class KeepRunningProvider
    extends $FunctionalProvider<KeepRunning, KeepRunning, KeepRunning>
    with $Provider<KeepRunning> {
  KeepRunningProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'keepRunningProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keepRunningHash();

  @$internal
  @override
  $ProviderElement<KeepRunning> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  KeepRunning create(Ref ref) {
    return keepRunning(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KeepRunning value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KeepRunning>(value),
    );
  }
}

String _$keepRunningHash() => r'e3401800c689b495d19a907c8887a17a338bb360';
