// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pair_storage_name.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The connection name of a sync pair's storage side: the remote end of the
/// pair. Null when the pair or its storage is unknown.

@ProviderFor(pairStorageName)
final pairStorageNameProvider = PairStorageNameFamily._();

/// The connection name of a sync pair's storage side: the remote end of the
/// pair. Null when the pair or its storage is unknown.

final class PairStorageNameProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, FutureOr<String?>>
    with $FutureModifier<String?>, $FutureProvider<String?> {
  /// The connection name of a sync pair's storage side: the remote end of the
  /// pair. Null when the pair or its storage is unknown.
  PairStorageNameProvider._({
    required PairStorageNameFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'pairStorageNameProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$pairStorageNameHash();

  @override
  String toString() {
    return r'pairStorageNameProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String?> create(Ref ref) {
    final argument = this.argument as String;
    return pairStorageName(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PairStorageNameProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$pairStorageNameHash() => r'aace689ad455daf0d5420dd5b0ecd8f9cfe0d7ae';

/// The connection name of a sync pair's storage side: the remote end of the
/// pair. Null when the pair or its storage is unknown.

final class PairStorageNameFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String?>, String> {
  PairStorageNameFamily._()
    : super(
        retry: null,
        name: r'pairStorageNameProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The connection name of a sync pair's storage side: the remote end of the
  /// pair. Null when the pair or its storage is unknown.

  PairStorageNameProvider call(String pairId) =>
      PairStorageNameProvider._(argument: pairId, from: this);

  @override
  String toString() => r'pairStorageNameProvider';
}
