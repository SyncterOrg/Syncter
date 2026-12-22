import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../data/engine_account.dart';
import '../data/workspace_admin_models.dart';

part 'workspace_admin_providers.g.dart';

/// The policy object of one workspace. Needs `manage_policies`.
@riverpod
Future<Map<String, dynamic>> workspacePolicies(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspacePolicies(workspaceId);
}

/// Active members who may approve a restore of this workspace's backups.
@riverpod
Future<List<RestoreApprover>> restoreApproversFor(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).restoreApprovers(workspaceId);
}

/// Company sign-in of one workspace; null when none is set.
@riverpod
Future<WorkspaceSso?> workspaceSso(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspaceSso(workspaceId);
}

/// Domains claimed by one workspace, for company sign-in.
@riverpod
Future<List<WorkspaceDomain>> workspaceDomains(Ref ref, String workspaceId) {
  return ref.read(engineAccountProvider).workspaceDomains(workspaceId);
}

/// Restore requests this account may see (all pending ones for an approver).
@riverpod
Future<List<WorkspaceRestoreRequest>> restoreRequestsFor(
  Ref ref,
  String workspaceId,
) {
  return ref.read(engineAccountProvider).restoreRequests(workspaceId);
}

/// The workspace a backup belongs to: `''` for Personal or an unknown backup.
@riverpod
Future<String> backupWorkspaceId(Ref ref, String backupId) async {
  if (backupId.isEmpty) return '';
  final rows = await ref.read(ffiRepositoryProvider).listBackupSettings();
  for (final row in rows) {
    if ((row['id'] ?? '').toString() == backupId) {
      return (row['workspaceId'] ?? '').toString();
    }
  }
  return '';
}

/// The audit log of one workspace, newest first, with the kind chip applied
/// on the server. Pages continue with [loadMore].
@riverpod
class AuditLog extends _$AuditLog {
  String _workspaceId = '';
  String _kind = '';

  @override
  Future<AuditPage> build(String workspaceId) {
    _workspaceId = workspaceId;
    return _fetch();
  }

  /// The chip now shown: `''` (All), `restore`, `delete` or `member`.
  String get kind => _kind;

  Future<void> setKind(String kind) async {
    _kind = kind;
    state = await AsyncValue.guard(_fetch);
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || current.nextBefore == 0) return;
    final next = await _fetch(before: current.nextBefore);
    state = AsyncData(current.append(next));
  }

  Future<AuditPage> _fetch({int? before}) {
    return ref
        .read(engineAccountProvider)
        .auditList(workspaceId: _workspaceId, before: before, kind: _kind);
  }
}

/// Whether the viewer's role in [workspace] holds [permission]. False until
/// the roles load, so a screen never offers an action it cannot check.
bool holdsWorkspacePermission(
  WorkspaceRoles? roles,
  AccountWorkspace? workspace,
  String permission,
) {
  if (roles == null || workspace == null) return false;
  return roles.permissionsOf(workspace.role).contains(permission);
}
