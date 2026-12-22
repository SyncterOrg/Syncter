// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'activity_jobs.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Jobs registered directly by long operations (such as
/// `showCancellableProgress`) and by runners without a Riverpod state.

@ProviderFor(RegisteredActivityJobs)
final registeredActivityJobsProvider = RegisteredActivityJobsProvider._();

/// Jobs registered directly by long operations (such as
/// `showCancellableProgress`) and by runners without a Riverpod state.
final class RegisteredActivityJobsProvider
    extends $NotifierProvider<RegisteredActivityJobs, List<ActivityJob>> {
  /// Jobs registered directly by long operations (such as
  /// `showCancellableProgress`) and by runners without a Riverpod state.
  RegisteredActivityJobsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'registeredActivityJobsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$registeredActivityJobsHash();

  @$internal
  @override
  RegisteredActivityJobs create() => RegisteredActivityJobs();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ActivityJob> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ActivityJob>>(value),
    );
  }
}

String _$registeredActivityJobsHash() =>
    r'2550602dc50dd2f86dca6ec4037e4dc4e940e483';

/// Jobs registered directly by long operations (such as
/// `showCancellableProgress`) and by runners without a Riverpod state.

abstract class _$RegisteredActivityJobs extends $Notifier<List<ActivityJob>> {
  List<ActivityJob> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<ActivityJob>, List<ActivityJob>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<ActivityJob>, List<ActivityJob>>,
              List<ActivityJob>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Folder sync pairs are tracked by [FolderSyncRunner] without a state
/// provider. Watch the run ledger for a running run; only while one exists
/// sample it on a 2 s tick and keep the active pairs as jobs. The scheduler
/// and the command line write the same ledger, so their runs show here too.
/// A run whose heartbeat stopped was killed: it is closed, not shown.

@ProviderFor(FolderSyncActivityJobs)
final folderSyncActivityJobsProvider = FolderSyncActivityJobsProvider._();

/// Folder sync pairs are tracked by [FolderSyncRunner] without a state
/// provider. Watch the run ledger for a running run; only while one exists
/// sample it on a 2 s tick and keep the active pairs as jobs. The scheduler
/// and the command line write the same ledger, so their runs show here too.
/// A run whose heartbeat stopped was killed: it is closed, not shown.
final class FolderSyncActivityJobsProvider
    extends $NotifierProvider<FolderSyncActivityJobs, List<ActivityJob>> {
  /// Folder sync pairs are tracked by [FolderSyncRunner] without a state
  /// provider. Watch the run ledger for a running run; only while one exists
  /// sample it on a 2 s tick and keep the active pairs as jobs. The scheduler
  /// and the command line write the same ledger, so their runs show here too.
  /// A run whose heartbeat stopped was killed: it is closed, not shown.
  FolderSyncActivityJobsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'folderSyncActivityJobsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$folderSyncActivityJobsHash();

  @$internal
  @override
  FolderSyncActivityJobs create() => FolderSyncActivityJobs();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ActivityJob> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ActivityJob>>(value),
    );
  }
}

String _$folderSyncActivityJobsHash() =>
    r'c5bcc53c7006f8ebc99a140cbfdcb1468f2e993e';

/// Folder sync pairs are tracked by [FolderSyncRunner] without a state
/// provider. Watch the run ledger for a running run; only while one exists
/// sample it on a 2 s tick and keep the active pairs as jobs. The scheduler
/// and the command line write the same ledger, so their runs show here too.
/// A run whose heartbeat stopped was killed: it is closed, not shown.

abstract class _$FolderSyncActivityJobs extends $Notifier<List<ActivityJob>> {
  List<ActivityJob> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<ActivityJob>, List<ActivityJob>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<ActivityJob>, List<ActivityJob>>,
              List<ActivityJob>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The maintenance step currently running, observed from the runner's
/// notifier so a check or cleanup appears in the pill, list and Activity screen while it runs.

@ProviderFor(MaintenanceActivity)
final maintenanceActivityProvider = MaintenanceActivityProvider._();

/// The maintenance step currently running, observed from the runner's
/// notifier so a check or cleanup appears in the pill, list and Activity screen while it runs.
final class MaintenanceActivityProvider
    extends $NotifierProvider<MaintenanceActivity, MaintenanceJob?> {
  /// The maintenance step currently running, observed from the runner's
  /// notifier so a check or cleanup appears in the pill, list and Activity screen while it runs.
  MaintenanceActivityProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'maintenanceActivityProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$maintenanceActivityHash();

  @$internal
  @override
  MaintenanceActivity create() => MaintenanceActivity();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MaintenanceJob? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MaintenanceJob?>(value),
    );
  }
}

String _$maintenanceActivityHash() =>
    r'92dc67b22ab5fdbc9a6197f5b4593c3e5095b2b8';

/// The maintenance step currently running, observed from the runner's
/// notifier so a check or cleanup appears in the pill, list and Activity screen while it runs.

abstract class _$MaintenanceActivity extends $Notifier<MaintenanceJob?> {
  MaintenanceJob? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MaintenanceJob?, MaintenanceJob?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MaintenanceJob?, MaintenanceJob?>,
              MaintenanceJob?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Cleanups waiting for a backup or sync of their storage, shown in the Backup
/// queue and Activity until they run.

@ProviderFor(WaitingCleanups)
final waitingCleanupsProvider = WaitingCleanupsProvider._();

/// Cleanups waiting for a backup or sync of their storage, shown in the Backup
/// queue and Activity until they run.
final class WaitingCleanupsProvider
    extends $NotifierProvider<WaitingCleanups, List<WaitingCleanup>> {
  /// Cleanups waiting for a backup or sync of their storage, shown in the Backup
  /// queue and Activity until they run.
  WaitingCleanupsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'waitingCleanupsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$waitingCleanupsHash();

  @$internal
  @override
  WaitingCleanups create() => WaitingCleanups();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<WaitingCleanup> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<WaitingCleanup>>(value),
    );
  }
}

String _$waitingCleanupsHash() => r'6ab4b94477ca450a22c8b7f588b6006d69b6682c';

/// Cleanups waiting for a backup or sync of their storage, shown in the Backup
/// queue and Activity until they run.

abstract class _$WaitingCleanups extends $Notifier<List<WaitingCleanup>> {
  List<WaitingCleanup> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<WaitingCleanup>, List<WaitingCleanup>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<WaitingCleanup>, List<WaitingCleanup>>,
              List<WaitingCleanup>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// All running and queued jobs, running ones first.

@ProviderFor(ActivityJobs)
final activityJobsProvider = ActivityJobsProvider._();

/// All running and queued jobs, running ones first.
final class ActivityJobsProvider
    extends $NotifierProvider<ActivityJobs, List<ActivityJob>> {
  /// All running and queued jobs, running ones first.
  ActivityJobsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activityJobsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activityJobsHash();

  @$internal
  @override
  ActivityJobs create() => ActivityJobs();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ActivityJob> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ActivityJob>>(value),
    );
  }
}

String _$activityJobsHash() => r'6d46769983d253018a0690503168d0d7694da900';

/// All running and queued jobs, running ones first.

abstract class _$ActivityJobs extends $Notifier<List<ActivityJob>> {
  List<ActivityJob> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<ActivityJob>, List<ActivityJob>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<ActivityJob>, List<ActivityJob>>,
              List<ActivityJob>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Number of running and queued jobs, for the Activity badge.

@ProviderFor(activeJobCount)
final activeJobCountProvider = ActiveJobCountProvider._();

/// Number of running and queued jobs, for the Activity badge.

final class ActiveJobCountProvider extends $FunctionalProvider<int, int, int>
    with $Provider<int> {
  /// Number of running and queued jobs, for the Activity badge.
  ActiveJobCountProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeJobCountProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeJobCountHash();

  @$internal
  @override
  $ProviderElement<int> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  int create(Ref ref) {
    return activeJobCount(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$activeJobCountHash() => r'cc70e602298427bf80508531ea005e9bdb987931';
