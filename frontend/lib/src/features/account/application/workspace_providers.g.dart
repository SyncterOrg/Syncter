// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'workspace_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The workspaces this account belongs to. Empty when signed out. When the
/// space this device shows is no longer listed (removed or deleted), the
/// device goes back to Personal.

@ProviderFor(accountWorkspaces)
final accountWorkspacesProvider = AccountWorkspacesProvider._();

/// The workspaces this account belongs to. Empty when signed out. When the
/// space this device shows is no longer listed (removed or deleted), the
/// device goes back to Personal.

final class AccountWorkspacesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AccountWorkspace>>,
          List<AccountWorkspace>,
          FutureOr<List<AccountWorkspace>>
        >
    with
        $FutureModifier<List<AccountWorkspace>>,
        $FutureProvider<List<AccountWorkspace>> {
  /// The workspaces this account belongs to. Empty when signed out. When the
  /// space this device shows is no longer listed (removed or deleted), the
  /// device goes back to Personal.
  AccountWorkspacesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accountWorkspacesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accountWorkspacesHash();

  @$internal
  @override
  $FutureProviderElement<List<AccountWorkspace>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<AccountWorkspace>> create(Ref ref) {
    return accountWorkspaces(ref);
  }
}

String _$accountWorkspacesHash() => r'9b7f4f131f8d5611a01ecfcb5b47686a295fc04a';

/// The space this device shows: `''` for Personal, otherwise a workspace id.
/// Kept on this device only. Starts as Personal; [restore] takes the stored
/// choice once a signed-in account loads its workspaces.

@ProviderFor(ActiveSpace)
final activeSpaceProvider = ActiveSpaceProvider._();

/// The space this device shows: `''` for Personal, otherwise a workspace id.
/// Kept on this device only. Starts as Personal; [restore] takes the stored
/// choice once a signed-in account loads its workspaces.
final class ActiveSpaceProvider extends $NotifierProvider<ActiveSpace, String> {
  /// The space this device shows: `''` for Personal, otherwise a workspace id.
  /// Kept on this device only. Starts as Personal; [restore] takes the stored
  /// choice once a signed-in account loads its workspaces.
  ActiveSpaceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeSpaceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeSpaceHash();

  @$internal
  @override
  ActiveSpace create() => ActiveSpace();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$activeSpaceHash() => r'7e013282d2385b9e5d2d5312725f3ef097b24122';

/// The space this device shows: `''` for Personal, otherwise a workspace id.
/// Kept on this device only. Starts as Personal; [restore] takes the stored
/// choice once a signed-in account loads its workspaces.

abstract class _$ActiveSpace extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether a new backup may start in the space this device shows. Personal
/// always may. A workspace needs `create_backup` on the viewer's role, and
/// this device must hold the team key ("Waiting for your team" offers none).

@ProviderFor(canStartBackupInSpace)
final canStartBackupInSpaceProvider = CanStartBackupInSpaceProvider._();

/// Whether a new backup may start in the space this device shows. Personal
/// always may. A workspace needs `create_backup` on the viewer's role, and
/// this device must hold the team key ("Waiting for your team" offers none).

final class CanStartBackupInSpaceProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether a new backup may start in the space this device shows. Personal
  /// always may. A workspace needs `create_backup` on the viewer's role, and
  /// this device must hold the team key ("Waiting for your team" offers none).
  CanStartBackupInSpaceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'canStartBackupInSpaceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$canStartBackupInSpaceHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return canStartBackupInSpace(ref);
  }
}

String _$canStartBackupInSpaceHash() =>
    r'0e1e6d1b9fff6d9395a0798fb733f809f57339c2';

/// The storage connections the active workspace's backups use. Only these
/// are offered as storage in that workspace; a login no backup uses is not
/// listed, since the key store has no export that lists logins alone.

@ProviderFor(workspaceStorageConnections)
final workspaceStorageConnectionsProvider =
    WorkspaceStorageConnectionsProvider._();

/// The storage connections the active workspace's backups use. Only these
/// are offered as storage in that workspace; a login no backup uses is not
/// listed, since the key store has no export that lists logins alone.

final class WorkspaceStorageConnectionsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Connection>>,
          List<Connection>,
          FutureOr<List<Connection>>
        >
    with $FutureModifier<List<Connection>>, $FutureProvider<List<Connection>> {
  /// The storage connections the active workspace's backups use. Only these
  /// are offered as storage in that workspace; a login no backup uses is not
  /// listed, since the key store has no export that lists logins alone.
  WorkspaceStorageConnectionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'workspaceStorageConnectionsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$workspaceStorageConnectionsHash();

  @$internal
  @override
  $FutureProviderElement<List<Connection>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<Connection>> create(Ref ref) {
    return workspaceStorageConnections(ref);
  }
}

String _$workspaceStorageConnectionsHash() =>
    r'0f717d0611f7054e6fa925881e2f7d4c8b915e66';

/// Active members of one workspace, for the member count on the space rows.

@ProviderFor(workspaceMembers)
final workspaceMembersProvider = WorkspaceMembersFamily._();

/// Active members of one workspace, for the member count on the space rows.

final class WorkspaceMembersProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<AccountMember>>,
          List<AccountMember>,
          FutureOr<List<AccountMember>>
        >
    with
        $FutureModifier<List<AccountMember>>,
        $FutureProvider<List<AccountMember>> {
  /// Active members of one workspace, for the member count on the space rows.
  WorkspaceMembersProvider._({
    required WorkspaceMembersFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspaceMembersProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspaceMembersHash();

  @override
  String toString() {
    return r'workspaceMembersProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<AccountMember>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<AccountMember>> create(Ref ref) {
    final argument = this.argument as String;
    return workspaceMembers(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkspaceMembersProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspaceMembersHash() => r'2463b18c68e4711dfbeb9a847e53a7b63c16130e';

/// Active members of one workspace, for the member count on the space rows.

final class WorkspaceMembersFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<AccountMember>>, String> {
  WorkspaceMembersFamily._()
    : super(
        retry: null,
        name: r'workspaceMembersProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Active members of one workspace, for the member count on the space rows.

  WorkspaceMembersProvider call(String workspaceId) =>
      WorkspaceMembersProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspaceMembersProvider';
}

/// Pending invites of one workspace (email and link), for the members page.

@ProviderFor(workspaceInvites)
final workspaceInvitesProvider = WorkspaceInvitesFamily._();

/// Pending invites of one workspace (email and link), for the members page.

final class WorkspaceInvitesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<WorkspaceInvite>>,
          List<WorkspaceInvite>,
          FutureOr<List<WorkspaceInvite>>
        >
    with
        $FutureModifier<List<WorkspaceInvite>>,
        $FutureProvider<List<WorkspaceInvite>> {
  /// Pending invites of one workspace (email and link), for the members page.
  WorkspaceInvitesProvider._({
    required WorkspaceInvitesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspaceInvitesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspaceInvitesHash();

  @override
  String toString() {
    return r'workspaceInvitesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<WorkspaceInvite>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<WorkspaceInvite>> create(Ref ref) {
    final argument = this.argument as String;
    return workspaceInvites(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkspaceInvitesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspaceInvitesHash() => r'd0b6b9e321c128f5ec3705bc91bf2be65bcba908';

/// Pending invites of one workspace (email and link), for the members page.

final class WorkspaceInvitesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<WorkspaceInvite>>, String> {
  WorkspaceInvitesFamily._()
    : super(
        retry: null,
        name: r'workspaceInvitesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Pending invites of one workspace (email and link), for the members page.

  WorkspaceInvitesProvider call(String workspaceId) =>
      WorkspaceInvitesProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspaceInvitesProvider';
}

/// The secret parts of the invite links made in this run, by invite id. The
/// server gives each once and the app never stores it, so this only spares a
/// second link for the same copy.

@ProviderFor(InviteLinkTokens)
final inviteLinkTokensProvider = InviteLinkTokensProvider._();

/// The secret parts of the invite links made in this run, by invite id. The
/// server gives each once and the app never stores it, so this only spares a
/// second link for the same copy.
final class InviteLinkTokensProvider
    extends $NotifierProvider<InviteLinkTokens, Map<String, String>> {
  /// The secret parts of the invite links made in this run, by invite id. The
  /// server gives each once and the app never stores it, so this only spares a
  /// second link for the same copy.
  InviteLinkTokensProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inviteLinkTokensProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$inviteLinkTokensHash();

  @$internal
  @override
  InviteLinkTokens create() => InviteLinkTokens();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, String>>(value),
    );
  }
}

String _$inviteLinkTokensHash() => r'5f332567a8cd7ed079b040cb3e1f5d37258eb2ff';

/// The secret parts of the invite links made in this run, by invite id. The
/// server gives each once and the app never stores it, so this only spares a
/// second link for the same copy.

abstract class _$InviteLinkTokens extends $Notifier<Map<String, String>> {
  Map<String, String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, String>, Map<String, String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, String>, Map<String, String>>,
              Map<String, String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The roles of one workspace, to decide which actions an account may use.

@ProviderFor(workspaceRolesFor)
final workspaceRolesForProvider = WorkspaceRolesForFamily._();

/// The roles of one workspace, to decide which actions an account may use.

final class WorkspaceRolesForProvider
    extends
        $FunctionalProvider<
          AsyncValue<WorkspaceRoles>,
          WorkspaceRoles,
          FutureOr<WorkspaceRoles>
        >
    with $FutureModifier<WorkspaceRoles>, $FutureProvider<WorkspaceRoles> {
  /// The roles of one workspace, to decide which actions an account may use.
  WorkspaceRolesForProvider._({
    required WorkspaceRolesForFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'workspaceRolesForProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$workspaceRolesForHash();

  @override
  String toString() {
    return r'workspaceRolesForProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<WorkspaceRoles> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<WorkspaceRoles> create(Ref ref) {
    final argument = this.argument as String;
    return workspaceRolesFor(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is WorkspaceRolesForProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$workspaceRolesForHash() => r'd6ac818dccc2b5883937188251d064874426d6be';

/// The roles of one workspace, to decide which actions an account may use.

final class WorkspaceRolesForFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<WorkspaceRoles>, String> {
  WorkspaceRolesForFamily._()
    : super(
        retry: null,
        name: r'workspaceRolesForProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The roles of one workspace, to decide which actions an account may use.

  WorkspaceRolesForProvider call(String workspaceId) =>
      WorkspaceRolesForProvider._(argument: workspaceId, from: this);

  @override
  String toString() => r'workspaceRolesForProvider';
}
