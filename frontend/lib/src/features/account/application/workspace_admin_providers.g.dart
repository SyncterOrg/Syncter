// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'workspace_admin_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The policy object of one workspace. Needs `manage_policies`.

@ProviderFor(WorkspacePolicies)
final workspacePoliciesProvider = WorkspacePoliciesFamily._();

/// The policy object of one workspace. Needs `manage_policies`.
final class WorkspacePoliciesProvider
    extends $AsyncNotifierProvider<WorkspacePolicies, Map<String, dynamic>> {
  /// The policy object of one workspace. Needs `manage_policies`.
  WorkspacePoliciesProvider._({
    required WorkspacePoliciesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspacePoliciesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspacePoliciesHash();

  @override
  String toString() {
    return r'workspacePoliciesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  WorkspacePolicies create() => WorkspacePolicies();

  @override
  bool operator ==(Object other) {
    return other is WorkspacePoliciesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspacePoliciesHash() => r'df6bca8b8faafa528a2b367b38bbb2197829317e';

/// The policy object of one workspace. Needs `manage_policies`.

final class WorkspacePoliciesFamily extends $Family
    with
        $ClassFamilyOverride<
          WorkspacePolicies,
          AsyncValue<Map<String, dynamic>>,
          Map<String, dynamic>,
          FutureOr<Map<String, dynamic>>,
          String
        > {
  WorkspacePoliciesFamily._()
    : super(
        retry: null,
        name: r'workspacePoliciesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The policy object of one workspace. Needs `manage_policies`.

  WorkspacePoliciesProvider call(String workspaceId) =>
      WorkspacePoliciesProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspacePoliciesProvider';
}

/// The policy object of one workspace. Needs `manage_policies`.

abstract class _$WorkspacePolicies
    extends $AsyncNotifier<Map<String, dynamic>> {
  late final _$args = ref.$arg as String;
  String get workspaceId => _$args;

  FutureOr<Map<String, dynamic>> build(String workspaceId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<Map<String, dynamic>>, Map<String, dynamic>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<Map<String, dynamic>>,
                Map<String, dynamic>
              >,
              AsyncValue<Map<String, dynamic>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

/// Active members who may approve a restore of this workspace's backups.

@ProviderFor(restoreApproversFor)
final restoreApproversForProvider = RestoreApproversForFamily._();

/// Active members who may approve a restore of this workspace's backups.

final class RestoreApproversForProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<RestoreApprover>>,
          List<RestoreApprover>,
          FutureOr<List<RestoreApprover>>
        >
    with
        $FutureModifier<List<RestoreApprover>>,
        $FutureProvider<List<RestoreApprover>> {
  /// Active members who may approve a restore of this workspace's backups.
  RestoreApproversForProvider._({
    required RestoreApproversForFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'restoreApproversForProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$restoreApproversForHash();

  @override
  String toString() {
    return r'restoreApproversForProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<RestoreApprover>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<RestoreApprover>> create(Ref ref) {
    final argument = this.argument as String;
    return restoreApproversFor(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RestoreApproversForProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$restoreApproversForHash() =>
    r'16bb74c56aeade9051245364a8f0ca8453d82f5f';

/// Active members who may approve a restore of this workspace's backups.

final class RestoreApproversForFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<RestoreApprover>>, String> {
  RestoreApproversForFamily._()
    : super(
        retry: null,
        name: r'restoreApproversForProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Active members who may approve a restore of this workspace's backups.

  RestoreApproversForProvider call(String workspaceId) =>
      RestoreApproversForProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'restoreApproversForProvider';
}

/// Company sign-in of one workspace; null when none is set.

@ProviderFor(workspaceSso)
final workspaceSsoProvider = WorkspaceSsoFamily._();

/// Company sign-in of one workspace; null when none is set.

final class WorkspaceSsoProvider
    extends
        $FunctionalProvider<
          AsyncValue<WorkspaceSso?>,
          WorkspaceSso?,
          FutureOr<WorkspaceSso?>
        >
    with $FutureModifier<WorkspaceSso?>, $FutureProvider<WorkspaceSso?> {
  /// Company sign-in of one workspace; null when none is set.
  WorkspaceSsoProvider._({
    required WorkspaceSsoFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspaceSsoProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspaceSsoHash();

  @override
  String toString() {
    return r'workspaceSsoProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<WorkspaceSso?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<WorkspaceSso?> create(Ref ref) {
    final argument = this.argument as String;
    return workspaceSso(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkspaceSsoProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspaceSsoHash() => r'dd8f50d0b6baa42d72363756953d30a554b1e0c6';

/// Company sign-in of one workspace; null when none is set.

final class WorkspaceSsoFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<WorkspaceSso?>, String> {
  WorkspaceSsoFamily._()
    : super(
        retry: null,
        name: r'workspaceSsoProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Company sign-in of one workspace; null when none is set.

  WorkspaceSsoProvider call(String workspaceId) =>
      WorkspaceSsoProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspaceSsoProvider';
}

/// Domains claimed by one workspace, for company sign-in.

@ProviderFor(workspaceDomains)
final workspaceDomainsProvider = WorkspaceDomainsFamily._();

/// Domains claimed by one workspace, for company sign-in.

final class WorkspaceDomainsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkspaceDomain>>,
          List<WorkspaceDomain>,
          FutureOr<List<WorkspaceDomain>>
        >
    with
        $FutureModifier<List<WorkspaceDomain>>,
        $FutureProvider<List<WorkspaceDomain>> {
  /// Domains claimed by one workspace, for company sign-in.
  WorkspaceDomainsProvider._({
    required WorkspaceDomainsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspaceDomainsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspaceDomainsHash();

  @override
  String toString() {
    return r'workspaceDomainsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<WorkspaceDomain>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<WorkspaceDomain>> create(Ref ref) {
    final argument = this.argument as String;
    return workspaceDomains(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkspaceDomainsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspaceDomainsHash() => r'01120094b03c4b50d152fe3e1bf604e52c8f9e25';

/// Domains claimed by one workspace, for company sign-in.

final class WorkspaceDomainsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<WorkspaceDomain>>, String> {
  WorkspaceDomainsFamily._()
    : super(
        retry: null,
        name: r'workspaceDomainsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Domains claimed by one workspace, for company sign-in.

  WorkspaceDomainsProvider call(String workspaceId) =>
      WorkspaceDomainsProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspaceDomainsProvider';
}

/// Restore requests this account may see (all pending ones for an approver).

@ProviderFor(restoreRequestsFor)
final restoreRequestsForProvider = RestoreRequestsForFamily._();

/// Restore requests this account may see (all pending ones for an approver).

final class RestoreRequestsForProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkspaceRestoreRequest>>,
          List<WorkspaceRestoreRequest>,
          FutureOr<List<WorkspaceRestoreRequest>>
        >
    with
        $FutureModifier<List<WorkspaceRestoreRequest>>,
        $FutureProvider<List<WorkspaceRestoreRequest>> {
  /// Restore requests this account may see (all pending ones for an approver).
  RestoreRequestsForProvider._({
    required RestoreRequestsForFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'restoreRequestsForProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$restoreRequestsForHash();

  @override
  String toString() {
    return r'restoreRequestsForProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<WorkspaceRestoreRequest>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<WorkspaceRestoreRequest>> create(Ref ref) {
    final argument = this.argument as String;
    return restoreRequestsFor(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RestoreRequestsForProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$restoreRequestsForHash() =>
    r'146e621c219bac5328b417f4541ff019bb76e7d5';

/// Restore requests this account may see (all pending ones for an approver).

final class RestoreRequestsForFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<WorkspaceRestoreRequest>>,
          String
        > {
  RestoreRequestsForFamily._()
    : super(
        retry: null,
        name: r'restoreRequestsForProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Restore requests this account may see (all pending ones for an approver).

  RestoreRequestsForProvider call(String workspaceId) =>
      RestoreRequestsForProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'restoreRequestsForProvider';
}

/// Whether this account answers the restore requests of the workspace. Any
/// member can be a named approver, with or without the right to restore; the
/// server tells the names only to those who may restore, and the waiting
/// requests only to an approver.

@ProviderFor(answersRestoreRequests)
final answersRestoreRequestsProvider = AnswersRestoreRequestsFamily._();

/// Whether this account answers the restore requests of the workspace. Any
/// member can be a named approver, with or without the right to restore; the
/// server tells the names only to those who may restore, and the waiting
/// requests only to an approver.

final class AnswersRestoreRequestsProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether this account answers the restore requests of the workspace. Any
  /// member can be a named approver, with or without the right to restore; the
  /// server tells the names only to those who may restore, and the waiting
  /// requests only to an approver.
  AnswersRestoreRequestsProvider._({
    required AnswersRestoreRequestsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'answersRestoreRequestsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$answersRestoreRequestsHash();

  @override
  String toString() {
    return r'answersRestoreRequestsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    final argument = this.argument as String;
    return answersRestoreRequests(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is AnswersRestoreRequestsProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$answersRestoreRequestsHash() =>
    r'd122507ce670d3ad6477f09c34cca64ff01ba383';

/// Whether this account answers the restore requests of the workspace. Any
/// member can be a named approver, with or without the right to restore; the
/// server tells the names only to those who may restore, and the waiting
/// requests only to an approver.

final class AnswersRestoreRequestsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<bool>, String> {
  AnswersRestoreRequestsFamily._()
    : super(
        retry: null,
        name: r'answersRestoreRequestsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether this account answers the restore requests of the workspace. Any
  /// member can be a named approver, with or without the right to restore; the
  /// server tells the names only to those who may restore, and the waiting
  /// requests only to an approver.

  AnswersRestoreRequestsProvider call(String workspaceId) =>
      AnswersRestoreRequestsProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'answersRestoreRequestsProvider';
}

/// The workspace a backup belongs to: `''` for Personal or an unknown backup.

@ProviderFor(backupWorkspaceId)
final backupWorkspaceIdProvider = BackupWorkspaceIdFamily._();

/// The workspace a backup belongs to: `''` for Personal or an unknown backup.

final class BackupWorkspaceIdProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// The workspace a backup belongs to: `''` for Personal or an unknown backup.
  BackupWorkspaceIdProvider._({
    required BackupWorkspaceIdFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'backupWorkspaceIdProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$backupWorkspaceIdHash();

  @override
  String toString() {
    return r'backupWorkspaceIdProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    final argument = this.argument as String;
    return backupWorkspaceId(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is BackupWorkspaceIdProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$backupWorkspaceIdHash() => r'8c8dd6a6c7dfe2054c055ef087d1416800731671';

/// The workspace a backup belongs to: `''` for Personal or an unknown backup.

final class BackupWorkspaceIdFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<String>, String> {
  BackupWorkspaceIdFamily._()
    : super(
        retry: null,
        name: r'backupWorkspaceIdProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The workspace a backup belongs to: `''` for Personal or an unknown backup.

  BackupWorkspaceIdProvider call(String backupId) =>
      BackupWorkspaceIdProvider._(argument: backupId, from: this);

  @override
  String toString() => r'backupWorkspaceIdProvider';
}

/// The audit log of one workspace, newest first, with the kind chip applied
/// on the server. Pages continue with [loadMore].

@ProviderFor(AuditLog)
final auditLogProvider = AuditLogFamily._();

/// The audit log of one workspace, newest first, with the kind chip applied
/// on the server. Pages continue with [loadMore].
final class AuditLogProvider
    extends $AsyncNotifierProvider<AuditLog, AuditPage> {
  /// The audit log of one workspace, newest first, with the kind chip applied
  /// on the server. Pages continue with [loadMore].
  AuditLogProvider._({
    required AuditLogFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'auditLogProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$auditLogHash();

  @override
  String toString() {
    return r'auditLogProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  AuditLog create() => AuditLog();

  @override
  bool operator ==(Object other) {
    return other is AuditLogProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$auditLogHash() => r'1c3f06a08210be100a1c65d04deedfe7a6dc0241';

/// The audit log of one workspace, newest first, with the kind chip applied
/// on the server. Pages continue with [loadMore].

final class AuditLogFamily extends $Family
    with
        $ClassFamilyOverride<
          AuditLog,
          AsyncValue<AuditPage>,
          AuditPage,
          FutureOr<AuditPage>,
          String
        > {
  AuditLogFamily._()
    : super(
        retry: null,
        name: r'auditLogProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The audit log of one workspace, newest first, with the kind chip applied
  /// on the server. Pages continue with [loadMore].

  AuditLogProvider call(String workspaceId) =>
      AuditLogProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'auditLogProvider';
}

/// The audit log of one workspace, newest first, with the kind chip applied
/// on the server. Pages continue with [loadMore].

abstract class _$AuditLog extends $AsyncNotifier<AuditPage> {
  late final _$args = ref.$arg as String;
  String get workspaceId => _$args;

  FutureOr<AuditPage> build(String workspaceId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<AuditPage>, AuditPage>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<AuditPage>, AuditPage>,
              AsyncValue<AuditPage>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
