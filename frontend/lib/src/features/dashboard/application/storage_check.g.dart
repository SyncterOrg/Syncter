// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'storage_check.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The last look at one backup's storage. The version list keeps showing the
/// stored versions while the storage cannot be opened, so this says next to it
/// that they were not checked.

@ProviderFor(StorageCheck)
final storageCheckProvider = StorageCheckFamily._();

/// The last look at one backup's storage. The version list keeps showing the
/// stored versions while the storage cannot be opened, so this says next to it
/// that they were not checked.
final class StorageCheckProvider
    extends $NotifierProvider<StorageCheck, StorageCheckResult> {
  /// The last look at one backup's storage. The version list keeps showing the
  /// stored versions while the storage cannot be opened, so this says next to it
  /// that they were not checked.
  StorageCheckProvider._({
    required StorageCheckFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'storageCheckProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storageCheckHash();

  @override
  String toString() {
    return r'storageCheckProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  StorageCheck create() => StorageCheck();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(StorageCheckResult value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<StorageCheckResult>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is StorageCheckProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storageCheckHash() => r'822ef67b1805f323daa937db7e4b4fb7198f124d';

/// The last look at one backup's storage. The version list keeps showing the
/// stored versions while the storage cannot be opened, so this says next to it
/// that they were not checked.

final class StorageCheckFamily extends $Family
    with
        $ClassFamilyOverride<
          StorageCheck,
          StorageCheckResult,
          StorageCheckResult,
          StorageCheckResult,
          String
        > {
  StorageCheckFamily._()
    : super(
        retry: null,
        name: r'storageCheckProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The last look at one backup's storage. The version list keeps showing the
  /// stored versions while the storage cannot be opened, so this says next to it
  /// that they were not checked.

  StorageCheckProvider call(String repositoryId) =>
      StorageCheckProvider._(argument: repositoryId, from: this);

  @override
  String toString() => r'storageCheckProvider';
}

/// The last look at one backup's storage. The version list keeps showing the
/// stored versions while the storage cannot be opened, so this says next to it
/// that they were not checked.

abstract class _$StorageCheck extends $Notifier<StorageCheckResult> {
  late final _$args = ref.$arg as String;
  String get repositoryId => _$args;

  StorageCheckResult build(String repositoryId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<StorageCheckResult, StorageCheckResult>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<StorageCheckResult, StorageCheckResult>,
              StorageCheckResult,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
