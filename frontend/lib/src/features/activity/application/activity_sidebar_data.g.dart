// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'activity_sidebar_data.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The backup's sync policy, for the Activity sidebar's Backup settings rows.

@ProviderFor(repositoryPolicy)
final repositoryPolicyProvider = RepositoryPolicyFamily._();

/// The backup's sync policy, for the Activity sidebar's Backup settings rows.

final class RepositoryPolicyProvider
    extends
        $FunctionalProvider<
          AsyncValue<SyncPolicy>,
          SyncPolicy,
          FutureOr<SyncPolicy>
        >
    with $FutureModifier<SyncPolicy>, $FutureProvider<SyncPolicy> {
  /// The backup's sync policy, for the Activity sidebar's Backup settings rows.
  RepositoryPolicyProvider._({
    required RepositoryPolicyFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'repositoryPolicyProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$repositoryPolicyHash();

  @override
  String toString() {
    return r'repositoryPolicyProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<SyncPolicy> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<SyncPolicy> create(Ref ref) {
    final argument = this.argument as String;
    return repositoryPolicy(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RepositoryPolicyProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$repositoryPolicyHash() => r'0001260bb832ed78150b4cda6da78c9289960a02';

/// The backup's sync policy, for the Activity sidebar's Backup settings rows.

final class RepositoryPolicyFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<SyncPolicy>, String> {
  RepositoryPolicyFamily._()
    : super(
        retry: null,
        name: r'repositoryPolicyProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The backup's sync policy, for the Activity sidebar's Backup settings rows.

  RepositoryPolicyProvider call(String repositoryId) =>
      RepositoryPolicyProvider._(argument: repositoryId, from: this);

  @override
  String toString() => r'repositoryPolicyProvider';
}
