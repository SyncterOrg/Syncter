import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart' show appDatabaseProvider;
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/storage_login.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../data/engine_account.dart';
import '../data/workspace_space_store.dart';
import 'account_status_provider.dart';

part 'workspace_providers.g.dart';

/// The workspaces this account belongs to. Empty when signed out. When the
/// space this device shows is no longer listed (removed or deleted), the
/// device goes back to Personal.
@riverpod
Future<List<AccountWorkspace>> accountWorkspaces(Ref ref) async {
  final status = await ref.watch(engineAccountStatusProvider.future);
  if (!status.signedIn) return const [];
  await ref.read(activeSpaceProvider.notifier).restore();
  final workspaces = await ref.read(engineAccountProvider).workspaceList();
  final current = ref.read(activeSpaceProvider);
  if (current.isNotEmpty && !workspaces.any((w) => w.id == current)) {
    await ref.read(activeSpaceProvider.notifier).select('');
  }
  return workspaces;
}

/// The space this device shows: `''` for Personal, otherwise a workspace id.
/// Kept on this device only. Starts as Personal; [restore] takes the stored
/// choice once a signed-in account loads its workspaces.
@Riverpod(keepAlive: true)
class ActiveSpace extends _$ActiveSpace {
  bool _restored = false;

  @override
  String build() => '';

  Future<void> restore() async {
    if (_restored) return;
    _restored = true;
    final stored = await ref.read(workspaceSpaceStoreProvider).read();
    if (state.isEmpty) state = stored;
  }

  Future<void> select(String workspaceId) async {
    _restored = true;
    state = workspaceId;
    await ref.read(workspaceSpaceStoreProvider).write(workspaceId);
  }
}

/// Whether a new backup may start in the space this device shows. Personal
/// always may. A workspace needs `create_backup` on the viewer's role, and
/// this device must hold the team key ("Waiting for your team" offers none).
@riverpod
Future<bool> canStartBackupInSpace(Ref ref) async {
  final spaceId = ref.watch(activeSpaceProvider);
  if (spaceId.isEmpty) return true;
  final workspaces = await ref.watch(accountWorkspacesProvider.future);
  final matches = workspaces.where((w) => w.id == spaceId);
  if (matches.isEmpty) return false;
  final workspace = matches.first;
  if (workspace.waitingForTeam) return false;
  final roles = await ref.watch(workspaceRolesForProvider(spaceId).future);
  return roles.permissionsOf(workspace.role).contains('create_backup');
}

/// The storage connections the active workspace's backups use. Only these
/// are offered as storage in that workspace; a login no backup uses is not
/// listed, since the key store has no export that lists logins alone.
@riverpod
Future<List<Connection>> workspaceStorageConnections(Ref ref) async {
  final spaceId = ref.watch(activeSpaceProvider);
  if (spaceId.isEmpty) return const [];
  final rows = await ref.read(ffiRepositoryProvider).listBackupSettings();
  final tokens = <String>{
    for (final row in rows)
      if ((row['workspaceId'] ?? '').toString() == spaceId)
        (row['connection'] ?? '').toString(),
  }..remove('');
  final connections = await ref
      .read(connectionServiceProvider)
      .getAllConnections();
  return [
    for (final connection in connections)
      if (_isInTokens(storageLoginTokenOf(connection.rcloneConfig), tokens))
        connection,
  ];
}

bool _isInTokens(String? token, Set<String> tokens) =>
    token != null && tokens.contains(token);

/// Active members of one workspace, for the member count on the space rows.
@riverpod
Future<List<AccountMember>> workspaceMembers(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspaceMembers(workspaceId);
}

/// Pending invites of one workspace (email and link), for the members page.
@riverpod
Future<List<WorkspaceInvite>> workspaceInvites(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspaceInvites(workspaceId);
}

/// The secret parts of the invite links made in this run, by invite id. The
/// server gives each once and the app never stores it, so this only spares a
/// second link for the same copy.
@Riverpod(keepAlive: true)
class InviteLinkTokens extends _$InviteLinkTokens {
  @override
  Map<String, String> build() => const {};

  void keep(String inviteId, String token) =>
      state = {...state, inviteId: token};
}

/// The roles of one workspace, to decide which actions an account may use.
@riverpod
Future<WorkspaceRoles> workspaceRolesFor(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspaceRoles(workspaceId);
}

/// Device storage for the chosen space, in the same table as the other
/// device preferences.
final workspaceSpaceStoreProvider = Provider<WorkspaceSpaceStore>(
  (ref) => WorkspaceSpaceStore(ref.watch(appDatabaseProvider)),
);
