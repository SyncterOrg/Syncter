// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'device_condition_changes.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Counts the moments at which a backup that waits for power or a network may
/// be able to run: the charger or the network changed, or the app came back.

@ProviderFor(deviceConditionChanges)
final deviceConditionChangesProvider = DeviceConditionChangesProvider._();

/// Counts the moments at which a backup that waits for power or a network may
/// be able to run: the charger or the network changed, or the app came back.

final class DeviceConditionChangesProvider
    extends $FunctionalProvider<AsyncValue<int>, int, Stream<int>>
    with $FutureModifier<int>, $StreamProvider<int> {
  /// Counts the moments at which a backup that waits for power or a network may
  /// be able to run: the charger or the network changed, or the app came back.
  DeviceConditionChangesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceConditionChangesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceConditionChangesHash();

  @$internal
  @override
  $StreamProviderElement<int> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<int> create(Ref ref) {
    return deviceConditionChanges(ref);
  }
}

String _$deviceConditionChangesHash() =>
    r'78d009b052a92bcff8a4c536c4e71ced2379a576';
