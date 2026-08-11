// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository_setup_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(RepositorySetupController)
const repositorySetupControllerProvider = RepositorySetupControllerProvider._();

final class RepositorySetupControllerProvider
    extends
        $NotifierProvider<
          RepositorySetupController,
          AsyncValue<RepoSetupProgressState>
        > {
  const RepositorySetupControllerProvider._()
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
    r'2ae24c13107ed56eb8ce6db7c97d9ccd65236c36';

abstract class _$RepositorySetupController
    extends $Notifier<AsyncValue<RepoSetupProgressState>> {
  AsyncValue<RepoSetupProgressState> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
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
    element.handleValue(ref, created);
  }
}
