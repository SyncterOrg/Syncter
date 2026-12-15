// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pending_repository_removal_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Repository ids removed from the UI while their five-second Undo window is
/// open. Lists filter these ids out until the removal commits or is undone.

@ProviderFor(PendingRepositoryRemoval)
final pendingRepositoryRemovalProvider = PendingRepositoryRemovalProvider._();

/// Repository ids removed from the UI while their five-second Undo window is
/// open. Lists filter these ids out until the removal commits or is undone.
final class PendingRepositoryRemovalProvider
    extends $NotifierProvider<PendingRepositoryRemoval, Set<String>> {
  /// Repository ids removed from the UI while their five-second Undo window is
  /// open. Lists filter these ids out until the removal commits or is undone.
  PendingRepositoryRemovalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pendingRepositoryRemovalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pendingRepositoryRemovalHash();

  @$internal
  @override
  PendingRepositoryRemoval create() => PendingRepositoryRemoval();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$pendingRepositoryRemovalHash() =>
    r'2d99da8ffd63ed130585806a417776222ccfc9d3';

/// Repository ids removed from the UI while their five-second Undo window is
/// open. Lists filter these ids out until the removal commits or is undone.

abstract class _$PendingRepositoryRemoval extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
