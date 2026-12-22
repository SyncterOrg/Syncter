// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'latest_run_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The newest finished backup run of [repositoryId], read from records that
/// already persist: the activity ledger (manual and scheduled runs) and the
/// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
/// failure never erases the last amber line.

@ProviderFor(latestBackupRun)
final latestBackupRunProvider = LatestBackupRunFamily._();

/// The newest finished backup run of [repositoryId], read from records that
/// already persist: the activity ledger (manual and scheduled runs) and the
/// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
/// failure never erases the last amber line.

final class LatestBackupRunProvider
    extends
        $FunctionalProvider<
          AsyncValue<LatestBackupRun?>,
          LatestBackupRun?,
          FutureOr<LatestBackupRun?>
        >
    with $FutureModifier<LatestBackupRun?>, $FutureProvider<LatestBackupRun?> {
  /// The newest finished backup run of [repositoryId], read from records that
  /// already persist: the activity ledger (manual and scheduled runs) and the
  /// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
  /// failure never erases the last amber line.
  LatestBackupRunProvider._({
    required LatestBackupRunFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'latestBackupRunProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$latestBackupRunHash();

  @override
  String toString() {
    return r'latestBackupRunProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<LatestBackupRun?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<LatestBackupRun?> create(Ref ref) {
    final argument = this.argument as String;
    return latestBackupRun(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is LatestBackupRunProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$latestBackupRunHash() => r'dfbe868b68c593bf1e123475daa576744981aee8';

/// The newest finished backup run of [repositoryId], read from records that
/// already persist: the activity ledger (manual and scheduled runs) and the
/// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
/// failure never erases the last amber line.

final class LatestBackupRunFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<LatestBackupRun?>, String> {
  LatestBackupRunFamily._()
    : super(
        retry: null,
        name: r'latestBackupRunProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The newest finished backup run of [repositoryId], read from records that
  /// already persist: the activity ledger (manual and scheduled runs) and the
  /// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
  /// failure never erases the last amber line.

  LatestBackupRunProvider call(String repositoryId) =>
      LatestBackupRunProvider._(argument: repositoryId, from: this);

  @override
  String toString() => r'latestBackupRunProvider';
}

/// The newest finished run of one sync pair from `sync_runs.stats_json`.
/// Successful runs only, so a failure does not clear the amber line.

@ProviderFor(latestSyncPairRun)
final latestSyncPairRunProvider = LatestSyncPairRunFamily._();

/// The newest finished run of one sync pair from `sync_runs.stats_json`.
/// Successful runs only, so a failure does not clear the amber line.

final class LatestSyncPairRunProvider
    extends
        $FunctionalProvider<
          AsyncValue<LatestSyncPairRun?>,
          LatestSyncPairRun?,
          FutureOr<LatestSyncPairRun?>
        >
    with
        $FutureModifier<LatestSyncPairRun?>,
        $FutureProvider<LatestSyncPairRun?> {
  /// The newest finished run of one sync pair from `sync_runs.stats_json`.
  /// Successful runs only, so a failure does not clear the amber line.
  LatestSyncPairRunProvider._({
    required LatestSyncPairRunFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'latestSyncPairRunProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$latestSyncPairRunHash();

  @override
  String toString() {
    return r'latestSyncPairRunProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<LatestSyncPairRun?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<LatestSyncPairRun?> create(Ref ref) {
    final argument = this.argument as String;
    return latestSyncPairRun(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is LatestSyncPairRunProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$latestSyncPairRunHash() => r'ee1648d7c89d11b086e9a1f45fea67efbc23d55b';

/// The newest finished run of one sync pair from `sync_runs.stats_json`.
/// Successful runs only, so a failure does not clear the amber line.

final class LatestSyncPairRunFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<LatestSyncPairRun?>, String> {
  LatestSyncPairRunFamily._()
    : super(
        retry: null,
        name: r'latestSyncPairRunProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The newest finished run of one sync pair from `sync_runs.stats_json`.
  /// Successful runs only, so a failure does not clear the amber line.

  LatestSyncPairRunProvider call(String pairId) =>
      LatestSyncPairRunProvider._(argument: pairId, from: this);

  @override
  String toString() => r'latestSyncPairRunProvider';
}
