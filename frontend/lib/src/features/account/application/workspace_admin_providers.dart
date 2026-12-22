import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../data/engine_account.dart';
import '../data/workspace_admin_models.dart';
import 'account_status_provider.dart';
import 'workspace_providers.dart';

part 'workspace_admin_providers.g.dart';

/// The policy object of one workspace. Needs `manage_policies`.
@riverpod
class WorkspacePolicies extends _$WorkspacePolicies {
  Future<void> _last = Future.value();

  @override
  Future<Map<String, dynamic>> build(String workspaceId) {
    return ref.read(engineAccountProvider).workspacePolicies(workspaceId);
  }

  /// Saves one change. Changes run one after the other, each on the policy the
  /// one before it saved: a save sends the whole object, so two at once would
  /// undo each other. When somebody else changed the policy meanwhile, the
  /// server refuses, and the page loads what is there now.
  Future<void> change(
    Map<String, dynamic> Function(Map<String, dynamic> current) edit,
  ) {
    final engine = ref.read(engineAccountProvider);
    final run = _last.then((_) async {
      if (!ref.mounted) return;
      final current = await future;
      try {
        final saved = await engine.workspaceSavePolicies(
          workspaceId: workspaceId,
          policies: edit(current),
        );
        if (ref.mounted) state = AsyncData(saved);
      } on FfiException catch (error) {
        if (error.code == 'policy_changed' && ref.mounted) ref.invalidateSelf();
        rethrow;
      }
    });
    _last = run.then((_) {}, onError: (_) {});
    return run;
  }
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

/// Whether this account answers the restore requests of the workspace. Any
/// member can be a named approver, with or without the right to restore; the
/// server tells the names only to those who may restore, and the waiting
/// requests only to an approver.
@riverpod
Future<bool> answersRestoreRequests(Ref ref, String workspaceId) async {
  final roles = await ref.watch(workspaceRolesForProvider(workspaceId).future);
  final workspaces = await ref.watch(accountWorkspacesProvider.future);
  final workspace = workspaces.where((w) => w.id == workspaceId).firstOrNull;
  if (holdsWorkspacePermission(roles, workspace, 'restore')) {
    final status = await ref.watch(engineAccountStatusProvider.future);
    final approvers = await ref.watch(
      restoreApproversForProvider(workspaceId).future,
    );
    return approvers.any(
      (a) => a.email.toLowerCase() == status.email.toLowerCase(),
    );
  }
  final requests = await ref.watch(
    restoreRequestsForProvider(workspaceId).future,
  );
  return requests.isNotEmpty;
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
  // Goes up with each chip: an answer for an older chip is dropped.
  int _ask = 0;
  bool _loadingMore = false;

  @override
  Future<AuditPage> build(String workspaceId) {
    _workspaceId = workspaceId;
    return _fetch();
  }

  /// The chip now shown: `''` (All), `restore`, `delete` or `member`.
  String get kind => _kind;

  Future<void> setKind(String kind) async {
    _kind = kind;
    final ask = ++_ask;
    final page = await AsyncValue.guard(_fetch);
    if (ask == _ask && ref.mounted) state = page;
  }

  /// Throws when the next page does not load; the pages so far stay.
  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (_loadingMore || current == null || current.nextBefore == 0) return;
    _loadingMore = true;
    final ask = _ask;
    try {
      final next = await _fetch(before: current.nextBefore);
      if (ask == _ask && ref.mounted) state = AsyncData(current.append(next));
    } finally {
      _loadingMore = false;
    }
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
