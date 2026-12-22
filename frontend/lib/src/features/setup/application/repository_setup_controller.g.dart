// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository_setup_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(RepositorySetupController)
final repositorySetupControllerProvider = RepositorySetupControllerProvider._();

final class RepositorySetupControllerProvider
    extends
        $NotifierProvider<
          RepositorySetupController,
          AsyncValue<RepoSetupProgressState>
        > {
  RepositorySetupControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'repositorySetupControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$repositorySetupControllerHash();

  @$internal
  @override
  RepositorySetupController create() => RepositorySetupController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AsyncValue<RepoSetupProgressState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AsyncValue<RepoSetupProgressState>>(
        value,
      ),
    );
  }
}

String _$repositorySetupControllerHash() =>
    r'2fe90591653c214461552bbe412333c05e1d46e6';

abstract class _$RepositorySetupController
    extends $Notifier<AsyncValue<RepoSetupProgressState>> {
  AsyncValue<RepoSetupProgressState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<RepoSetupProgressState>,
              AsyncValue<RepoSetupProgressState>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<RepoSetupProgressState>,
                AsyncValue<RepoSetupProgressState>
              >,
              AsyncValue<RepoSetupProgressState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
