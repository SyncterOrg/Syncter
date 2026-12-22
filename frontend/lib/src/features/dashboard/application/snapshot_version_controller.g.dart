// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'snapshot_version_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.

@ProviderFor(repositoryGroupedSnapshots)
final repositoryGroupedSnapshotsProvider = RepositoryGroupedSnapshotsFamily._();

/// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.

final class RepositoryGroupedSnapshotsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<SnapshotGroup>>,
          List<SnapshotGroup>,
          FutureOr<List<SnapshotGroup>>
        >
    with
        $FutureModifier<List<SnapshotGroup>>,
        $FutureProvider<List<SnapshotGroup>> {
  /// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.
  RepositoryGroupedSnapshotsProvider._({
    required RepositoryGroupedSnapshotsFamily super.from,
    required RepositoryConfig super.argument,
  }) : super(
         retry: null,
         name: r'repositoryGroupedSnapshotsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$repositoryGroupedSnapshotsHash();

  @override
  String toString() {
    return r'repositoryGroupedSnapshotsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<SnapshotGroup>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<SnapshotGroup>> create(Ref ref) {
    final argument = this.argument as RepositoryConfig;
    return repositoryGroupedSnapshots(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RepositoryGroupedSnapshotsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$repositoryGroupedSnapshotsHash() =>
    r'eabf14da3c217565574dc922dfda850c74732286';

/// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.

final class RepositoryGroupedSnapshotsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<SnapshotGroup>>,
          RepositoryConfig
        > {
  RepositoryGroupedSnapshotsFamily._()
    : super(
        retry: null,
        name: r'repositoryGroupedSnapshotsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Watches [repositorySnapshotsProvider] and groups snapshots by host+paths.

  RepositoryGroupedSnapshotsProvider call(RepositoryConfig repository) =>
      RepositoryGroupedSnapshotsProvider._(argument: repository, from: this);

  @override
  String toString() => r'repositoryGroupedSnapshotsProvider';
}

/// Computes the diff between two snapshot versions.

@ProviderFor(snapshotDiff)
final snapshotDiffProvider = SnapshotDiffFamily._();

/// Computes the diff between two snapshot versions.

final class SnapshotDiffProvider
    extends
        $FunctionalProvider<
          AsyncValue<DiffResult>,
          DiffResult,
          FutureOr<DiffResult>
        >
    with $FutureModifier<DiffResult>, $FutureProvider<DiffResult> {
  /// Computes the diff between two snapshot versions.
  SnapshotDiffProvider._({
    required SnapshotDiffFamily super.from,
    required ({
      RepositoryConfig repository,
      String snapshotId1,
      String snapshotId2,
    })
    super.argument,
  }) : super(
         retry: null,
         name: r'snapshotDiffProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$snapshotDiffHash();

  @override
  String toString() {
    return r'snapshotDiffProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<DiffResult> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<DiffResult> create(Ref ref) {
    final argument =
        this.argument
            as ({
              RepositoryConfig repository,
              String snapshotId1,
              String snapshotId2,
            });
    return snapshotDiff(
      ref,
      repository: argument.repository,
      snapshotId1: argument.snapshotId1,
      snapshotId2: argument.snapshotId2,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SnapshotDiffProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$snapshotDiffHash() => r'72123d85b323a005f95d6a1623f8626444464951';

/// Computes the diff between two snapshot versions.

final class SnapshotDiffFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<DiffResult>,
          ({
            RepositoryConfig repository,
            String snapshotId1,
            String snapshotId2,
          })
        > {
  SnapshotDiffFamily._()
    : super(
        retry: null,
        name: r'snapshotDiffProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Computes the diff between two snapshot versions.

  SnapshotDiffProvider call({
    required RepositoryConfig repository,
    required String snapshotId1,
    required String snapshotId2,
  }) => SnapshotDiffProvider._(
    argument: (
      repository: repository,
      snapshotId1: snapshotId1,
      snapshotId2: snapshotId2,
    ),
    from: this,
  );

  @override
  String toString() => r'snapshotDiffProvider';
}

/// The paused file download (extract selection), or null when none is paused.

@ProviderFor(ExtractPaused)
final extractPausedProvider = ExtractPausedProvider._();

/// The paused file download (extract selection), or null when none is paused.
final class ExtractPausedProvider
    extends $NotifierProvider<ExtractPaused, TransferRequest?> {
  /// The paused file download (extract selection), or null when none is paused.
  ExtractPausedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extractPausedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extractPausedHash();

  @$internal
  @override
  ExtractPaused create() => ExtractPaused();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TransferRequest? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TransferRequest?>(value),
    );
  }
}

String _$extractPausedHash() => r'83a7837daad4e77063ea44bdbc88fc318c4ddb9e';

/// The paused file download (extract selection), or null when none is paused.

abstract class _$ExtractPaused extends $Notifier<TransferRequest?> {
  TransferRequest? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TransferRequest?, TransferRequest?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TransferRequest?, TransferRequest?>,
              TransferRequest?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Controller for extract/restore progress polling.

@ProviderFor(ExtractProgressController)
final extractProgressControllerProvider = ExtractProgressControllerProvider._();

/// Controller for extract/restore progress polling.
final class ExtractProgressControllerProvider
    extends $NotifierProvider<ExtractProgressController, ExtractProgress> {
  /// Controller for extract/restore progress polling.
  ExtractProgressControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'extractProgressControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$extractProgressControllerHash();

  @$internal
  @override
  ExtractProgressController create() => ExtractProgressController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExtractProgress value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExtractProgress>(value),
    );
  }
}

String _$extractProgressControllerHash() =>
    r'e18a7eb55c142d1c26ef330b8a03ed5af90a622f';

/// Controller for extract/restore progress polling.

abstract class _$ExtractProgressController extends $Notifier<ExtractProgress> {
  ExtractProgress build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ExtractProgress, ExtractProgress>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ExtractProgress, ExtractProgress>,
              ExtractProgress,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
