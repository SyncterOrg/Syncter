import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/workspace_admin_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_admin_models.dart';
import 'package:syncter/src/features/account/presentation/audit_log_screen.dart';
import 'package:syncter/src/features/account/presentation/members_screens.dart';
import 'package:syncter/src/features/account/presentation/policies_screens.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';
import 'package:syncter/src/features/account/presentation/roles_screens.dart';
import 'package:syncter/src/features/account/presentation/team_device_screen.dart';
import 'package:syncter/src/features/account/presentation/workspace_page.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

/// A fake engine for the admin screens. It records every call and answers
/// from the fields below, which a test may change.
class _Admin {
  _Admin({this.role = 'owner'});

  String role;
  bool requireApproval = true;
  bool approversLeft = false;
  String approverEmail = 'priya@example.test';
  List<Map<String, dynamic>> requests = const [];
  String requestStatus = 'pending';

  /// The policy on the server when a test follows it; null answers [_policies].
  Map<String, dynamic>? policies;
  String? policyError;
  Completer<void>? auditGate;
  final List<(String, Map<String, dynamic>)> calls = [];

  Map<String, dynamic>? input(String export) {
    for (final c in calls.reversed) {
      if (c.$1 == export) return c.$2;
    }
    return null;
  }

  int count(String export) => calls.where((c) => c.$1 == export).length;

  static const _ws = {
    'id': 'ws-1',
    'name': 'Acme Design',
    'keyGeneration': 1,
    'keyChangeNeeded': false,
    'auditKeyChangeNeeded': false,
    'waitingForTeam': false,
    'status': 'active',
  };

  static const _presets = [
    {
      'id': 'owner',
      'name': 'Owner',
      'permissions': [
        'create_backup',
        'delete_versions',
        'delete_own_versions',
        'restore',
        'share',
        'manage_members',
        'manage_roles',
        'manage_policies',
        'view_audit_log',
      ],
    },
    {
      'id': 'admin',
      'name': 'Admin',
      'permissions': [
        'create_backup',
        'delete_versions',
        'delete_own_versions',
        'restore',
        'share',
        'manage_members',
        'manage_roles',
        'manage_policies',
        'view_audit_log',
      ],
    },
    {
      'id': 'member',
      'name': 'Member',
      'permissions': [
        'create_backup',
        'delete_own_versions',
        'restore',
        'share',
      ],
    },
    {
      'id': 'restore_only',
      'name': 'Restore only',
      'permissions': ['restore'],
    },
  ];

  static const _customRole = {
    'id': 'ops',
    'name': 'Backup operator',
    'permissions': ['create_backup', 'restore'],
  };

  static final _policies = <String, dynamic>{
    'version': 4,
    'require2FA': false,
    'whoCanDelete': 'members',
    'retentionLockDays': 0,
    'auditLog': true,
    'sharing': 'public',
    'allowedStorageTypes': <String>[],
    'restoreApproval': {
      'required': true,
      'approverIds': ['u-2'],
      'lifetime': '24h',
    },
    'devices': {'limit': 0, 'adminApproval': false, 'signInDays': 0},
    'blockWebApp': false,
    'teamKeyMode': 'company_sign_in',
    'ssoAutoJoin': 'approve_once',
  };

  static final _members = [
    {
      'userId': 'u-1',
      'email': 'priya@example.test',
      'role': 'owner',
      'roleName': 'Owner',
      'status': 'active',
    },
    {
      'userId': 'u-2',
      'email': 'sam@example.test',
      'role': 'admin',
      'roleName': 'Admin',
      'status': 'active',
    },
    {
      'userId': 'u-5',
      'email': 'me@example.test',
      'role': 'admin',
      'roleName': 'Admin',
      'status': 'active',
    },
  ];

  static final _now = DateTime.now().toUtc();

  static final _entries = [
    {
      'id': 5,
      'kind': 'restore',
      'action': 'restore_used',
      'at': _now.toIso8601String(),
      'actor': {'userId': 'u-3', 'email': 'lee@example.test'},
      'target': {'backupId': 'b-1', 'backupName': 'Design 2026'},
      'scope': 'whole_backup',
      'files': ['report.pdf', 'logo.svg'],
      'fileCount': 2,
    },
    {
      'id': 4,
      'kind': 'other',
      'action': 'policies_saved',
      'at': _now.subtract(const Duration(days: 1)).toIso8601String(),
      'actor': {'userId': 'u-1', 'email': 'priya@example.test'},
    },
    {
      'id': 3,
      'kind': 'member',
      'action': 'member_removed',
      'at': _now.subtract(const Duration(days: 2)).toIso8601String(),
      'actor': {'userId': 'u-1', 'email': 'priya@example.test'},
      'target': {'userId': 'u-4', 'email': 'sam@example.test'},
    },
    {
      'id': 2,
      'kind': 'restore',
      'action': 'restore_requested',
      'at': _now.subtract(const Duration(days: 3)).toIso8601String(),
      'actor': {'userId': 'u-3', 'email': 'lee@example.test'},
    },
    {
      'id': 1,
      'kind': 'member',
      'action': 'member_joined',
      'at': _now.subtract(const Duration(days: 4)).toIso8601String(),
      'actor': {'userId': 'u-6', 'email': 'kai@example.test'},
    },
  ];

  Map<String, dynamic> _request(String status) => {
    'id': 'rq-1',
    'backupId': 'b-1',
    'kind': 'restore',
    'status': status,
    'requesterUserId': 'u-3',
    'requesterEmail': 'lee@example.test',
    'requestedAt': _now.toIso8601String(),
    'lifetime': '24h',
    'consumed': false,
    'details': {
      'backupId': 'b-1',
      'backupName': 'Design 2026',
      'scope': 'whole_backup',
      'paths': <String>[],
      'itemCount': 0,
      'totalSize': 0,
    },
  };

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    Map<String, dynamic> ok([Map<String, dynamic> data = const {}]) => {
      'success': true,
      'exit_code': 0,
      'data': data,
    };
    switch (export) {
      case 'AccountWorkspaceList':
        return ok({
          'workspaces': [
            {..._ws, 'role': role, 'roleName': role},
          ],
        });
      case 'AccountWorkspaceMembers':
        return ok({'members': _members});
      case 'AccountWorkspaceRoles':
        return ok({
          'presets': _presets,
          'custom': [_customRole],
        });
      case 'AccountWorkspaceSaveRole':
        return ok({
          'role': {
            'id': input['roleId'] ?? 'new-role',
            'name': input['name'],
            'permissions': input['permissions'],
          },
        });
      case 'AccountWorkspaceDeleteRole':
      case 'AccountWorkspaceSetMemberRole':
        return ok({'success': true});
      case 'AccountWorkspaceSavePolicies':
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (policyError case final code?) {
          return {
            'success': false,
            'exit_code': 1,
            'error': code,
            'code': code,
          };
        }
        final sent = Map<String, dynamic>.of(
          input['policies'] as Map<String, dynamic>,
        );
        final version = (policies ?? _policies)['version'] as int?;
        // As the server does: a save must carry the version that was read.
        if (sent['version'] != version) {
          return {
            'success': false,
            'exit_code': 1,
            'error': 'stale',
            'code': 'policy_changed',
          };
        }
        policies = {...sent, 'version': (version ?? 0) + 1};
        return ok({'success': true, 'policies': policies});
      case 'AccountWorkspacePolicies':
        if (policies?['fail'] == true) {
          return {'success': false, 'exit_code': 1, 'error': '', 'code': 'x'};
        }
        return ok({'policies': policies ?? _policies});
      case 'AccountRestoreApprovers':
        return ok({
          'required': requireApproval,
          'approvers': requireApproval && !approversLeft
              ? [
                  {'userId': 'u-1', 'email': approverEmail},
                ]
              : <Object>[],
        });
      case 'AccountRestoreRequest':
        return ok({'request': _request('pending')});
      case 'AccountRestoreStatus':
        return ok({'request': _request(requestStatus)});
      case 'AccountRestoreUse':
        return ok({'request': _request('approved')});
      case 'AccountRestoreRequests':
        return ok({'requests': requests});
      case 'AccountAuditList':
        if (input['before'] != null) await auditGate?.future;
        return ok(_auditPage(input));
    }
    return ok();
  }

  /// Two entries a page, filtered by kind and cut off before [input.before].
  Map<String, dynamic> _auditPage(Map<String, dynamic> input) {
    final kind = input['kind'] as String?;
    final before = (input['before'] as num?)?.toInt();
    final matching = [
      for (final e in _entries)
        if ((kind == null || e['kind'] == kind) &&
            (before == null || (e['id'] as int) < before))
          e,
    ];
    final page = matching.take(2).toList();
    final more = matching.length > page.length;
    return {
      'entries': page,
      'nextBefore': more && page.isNotEmpty ? page.last['id'] : 0,
    };
  }
}

EngineAccountStatus _status() => const EngineAccountStatus(
  vaultOpen: true,
  signedIn: true,
  email: 'me@example.test',
  emailVerified: true,
  bundleOpen: true,
  setupPending: false,
  mfaPending: false,
  recoveryKeyUnconfirmed: false,
);

ProviderContainer _container(_Admin admin) {
  return ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(
        AppDatabase.test(NativeDatabase.memory()),
      ),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: admin.call,
        ),
      ),
      engineAccountStatusProvider.overrideWith((ref) async => _status()),
      syncServerUrlProvider.overrideWith((ref) async => 'https://server.test'),
    ],
  );
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget home, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 100));
}

/// A page with a button that runs the approval gate and keeps its answer.
class _GateHost extends ConsumerWidget {
  const _GateHost({required this.workspaceId, required this.answers});

  final String workspaceId;
  final List<bool> answers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('gate.open'),
          onPressed: () async {
            final ok = await requireRestoreApproval(
              context,
              ref,
              workspaceId: workspaceId,
              details: const RestoreRequestDetails(
                backupId: 'b-1',
                backupName: 'Design 2026',
                scope: 'whole_backup',
              ),
            );
            answers.add(ok);
          },
          child: const Text('Open'),
        ),
      ),
    );
  }
}

void main() {
  group('roles', () {
    testWidgets('a custom role is edited and saved with its permissions', (
      tester,
    ) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const RolesScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(const ValueKey('account.roles.custom.ops')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account.roles.perm.share')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RoleKeys.save));
      await tester.pumpAndSettle();
      final input = admin.input('AccountWorkspaceSaveRole')!;
      expect(input['roleId'], 'ops');
      expect(input['permissions'], ['create_backup', 'restore', 'share']);
    });

    testWidgets('a new role is created and a custom role deleted', (
      tester,
    ) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const RolesScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(RoleKeys.newRole));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(RoleKeys.name), 'Auditor');
      await tester.tap(
        find.byKey(const ValueKey('account.roles.perm.restore')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RoleKeys.save));
      await tester.pumpAndSettle();
      final created = admin.input('AccountWorkspaceSaveRole')!;
      expect(created.containsKey('roleId'), isFalse);
      expect(created['name'], 'Auditor');
      expect(created['permissions'], ['restore']);

      await tester.tap(find.byKey(const ValueKey('account.roles.custom.ops')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RoleKeys.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RoleKeys.confirmDelete));
      await tester.pumpAndSettle();
      expect(admin.input('AccountWorkspaceDeleteRole')!['roleId'], 'ops');
    });

    testWidgets('a member role is changed from the members page', (
      tester,
    ) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(const ValueKey('account.members.role.u-2')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('account.role.option.restore_only')),
      );
      await tester.pumpAndSettle();
      final input = admin.input('AccountWorkspaceSetMemberRole')!;
      expect(input['userId'], 'u-2');
      expect(input['role'], 'restore_only');
    });

    testWidgets('no remove and no role change on the viewer own row', (
      tester,
    ) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));
      expect(
        find.byKey(const ValueKey('account.members.role.u-5')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('account.members.u-5')));
      await tester.pumpAndSettle();
      expect(find.text('Remove me@example.test?'), findsNothing);
      expect(admin.count('AccountWorkspaceRemoveMember'), 0);
    });
  });

  group('policies', () {
    testWidgets('a policy change saves the whole object', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const PoliciesScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(PolicyKeys.require2fa));
      await tester.pumpAndSettle();
      final policies =
          admin.input('AccountWorkspaceSavePolicies')!['policies']
              as Map<String, dynamic>;
      expect(policies['require2FA'], isTrue);
      expect(policies['whoCanDelete'], 'members');
      expect(policies['version'], 4);
    });

    testWidgets('two quick changes are both kept', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const PoliciesScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(PolicyKeys.require2fa));
      await tester.ensureVisible(find.byKey(PolicyKeys.adminApproves));
      await tester.tap(find.byKey(PolicyKeys.adminApproves));
      await tester.pumpAndSettle();

      expect(admin.count('AccountWorkspaceSavePolicies'), 2);
      expect(admin.policies!['require2FA'], isTrue);
      expect((admin.policies!['devices'] as Map)['adminApproval'], isTrue);
    });

    testWidgets('a policy somebody else changed is loaded again', (
      tester,
    ) async {
      final admin = _Admin()..policyError = 'policy_changed';
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const PoliciesScreen(workspaceId: 'ws-1'));
      admin.policies = {..._Admin._policies, 'blockWebApp': true};
      await tester.tap(find.byKey(PolicyKeys.require2fa));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text('Somebody changed the policies. Check them and try again.'),
        findsOneWidget,
      );
      expect(find.text('Blocked'), findsOneWidget);
      expect(admin.count('AccountWorkspacePolicies'), 2);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('an approver who left is not saved again', (tester) async {
      final admin = _Admin()
        ..policies = {
          ..._Admin._policies,
          'restoreApproval': {
            'required': true,
            'approverIds': ['gone'],
            'lifetime': '24h',
          },
        };
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const RestoreApprovalPolicyScreen(workspaceId: 'ws-1'),
      );
      await tester.tap(find.byKey(PolicyKeys.approvers));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account.restore.pick.u-2')));
      await tester.pump();
      await tester.tap(find.byKey(PolicyKeys.saveApprovers));
      await tester.pumpAndSettle();

      expect((admin.policies!['restoreApproval'] as Map)['approverIds'], [
        'u-2',
      ]);
    });

    testWidgets('the restore approval page can load again', (tester) async {
      final admin = _Admin()..policies = {'fail': true};
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const RestoreApprovalPolicyScreen(workspaceId: 'ws-1'),
      );
      expect(find.byKey(PolicyKeys.requireApproval), findsNothing);
      admin.policies = null;
      await tester.tap(find.text('TRY AGAIN'));
      await tester.pumpAndSettle();
      expect(find.byKey(PolicyKeys.requireApproval), findsOneWidget);
    });

    testWidgets('a device limit is picked from the sheet', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const PoliciesScreen(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(PolicyKeys.deviceLimit));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account.option.10')));
      await tester.pumpAndSettle();
      final policies =
          admin.input('AccountWorkspaceSavePolicies')!['policies']
              as Map<String, dynamic>;
      expect((policies['devices'] as Map)['limit'], 10);
    });

    testWidgets('the policy row is hidden for a role without the right', (
      tester,
    ) async {
      final admin = _Admin(role: 'member');
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));
      await tester.pumpAndSettle();
      expect(find.byKey(WorkspacePageKeys.policies), findsNothing);
      expect(find.byKey(WorkspacePageKeys.roles), findsNothing);
      expect(find.byKey(WorkspacePageKeys.audit), findsNothing);
      expect(find.byKey(WorkspacePageKeys.teamDevice), findsNothing);
    });
  });

  group('restore approval', () {
    testWidgets('asks, waits, is approved and then used', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _GateHost(workspaceId: 'ws-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('gate.open')));
      await tester.pumpAndSettle();
      expect(find.text('Needs approval'), findsOneWidget);

      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      expect(admin.count('AccountRestoreRequest'), 1);
      expect(find.text('Waiting for an approver'), findsOneWidget);

      admin.requestStatus = 'approved';
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Restore approved'), findsOneWidget);
      await tester.tap(find.byKey(RestoreKeys.start));
      await tester.pumpAndSettle();
      expect(admin.count('AccountRestoreUse'), 1);
      expect(answers, [true]);
    });

    testWidgets('a denied restore ends without a restore', (tester) async {
      final admin = _Admin()..requestStatus = 'denied';
      final container = _container(admin);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _GateHost(workspaceId: 'ws-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('gate.open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Restore declined'), findsOneWidget);
      await tester.tap(find.byKey(RestoreKeys.back));
      await tester.pumpAndSettle();
      expect(admin.count('AccountRestoreUse'), 0);
      expect(answers, [false]);
    });

    testWidgets('an approval given after the person left is still used', (
      tester,
    ) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _GateHost(workspaceId: 'ws-1', answers: answers),
      );
      Future<void> open() async {
        await tester.tap(find.byKey(const ValueKey('gate.open')));
        await tester.pumpAndSettle();
      }

      Future<void> leave() async {
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      await leave();

      await open();
      expect(find.text('Waiting for an approver'), findsOneWidget);
      await leave();

      admin.requestStatus = 'approved';
      await open();
      expect(find.text('Restore approved'), findsOneWidget);
      await tester.tap(find.byKey(RestoreKeys.start));
      await tester.pumpAndSettle();
      // It lasts 24 hours, so the next restore uses it too.
      await open();
      await tester.tap(find.byKey(RestoreKeys.start));
      await tester.pumpAndSettle();

      expect(admin.count('AccountRestoreRequest'), 1);
      expect(admin.count('AccountRestoreUse'), 2);
      expect(answers, [false, false, true, true]);
    });

    testWidgets('only an approver gets the restore requests', (tester) async {
      Future<int> rows(_Admin admin) async {
        final container = _container(admin);
        await _pump(
          tester,
          container,
          const WorkspacePage(workspaceId: 'ws-1'),
        );
        final found = find
            .byKey(WorkspacePageKeys.restoreRequests)
            .evaluate()
            .length;
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        return found;
      }

      expect(await rows(_Admin()), 0);
      expect(await rows(_Admin()..approverEmail = 'Me@example.test'), 1);
      // A role without the right to restore: the server sends the waiting
      // requests to an approver only.
      expect(await rows(_Admin(role: 'viewer')), 0);
      final approver = _Admin(role: 'viewer');
      approver.requests = [approver._request('pending')];
      expect(await rows(approver), 1);
    });

    testWidgets('a request that cannot be opened says so', (tester) async {
      final admin = _Admin();
      admin.requests = [admin._request('pending')..remove('details')];
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const RestoreRequestsScreen(workspaceId: 'ws-1'),
        size: const Size(320, 700),
      );
      expect(find.text("What they want can't be shown here"), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('account.restore.request.rq-1')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Ask them before you approve.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a personal backup never asks', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _GateHost(workspaceId: '', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('gate.open')));
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(admin.count('AccountRestoreApprovers'), 0);
      expect(admin.count('AccountRestoreRequest'), 0);
    });

    testWidgets('a workspace that asks no approval restores at once', (
      tester,
    ) async {
      final admin = _Admin()..requireApproval = false;
      final container = _container(admin);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _GateHost(workspaceId: 'ws-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('gate.open')));
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(admin.count('AccountRestoreRequest'), 0);
    });
  });

  group('approval with nobody to approve', () {
    testWidgets('stops the restore when every approver left', (tester) async {
      final admin = _Admin()..approversLeft = true;
      final container = _container(admin);
      addTearDown(container.dispose);
      final errors = <Object>[];
      await _pump(
        tester,
        container,
        Consumer(
          builder: (context, ref, _) => TextButton(
            key: const ValueKey('gate.open'),
            onPressed: () async {
              try {
                await requireRestoreApproval(
                  context,
                  ref,
                  workspaceId: 'ws-1',
                  details: const RestoreRequestDetails(
                    backupId: 'b-1',
                    backupName: 'Design 2026',
                    scope: 'whole_backup',
                  ),
                );
              } on FfiException catch (error) {
                errors.add(error);
              }
            },
            child: const Text('Open'),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('gate.open')));
      await tester.pumpAndSettle();
      expect(errors, hasLength(1));
      expect((errors.single as FfiException).code, 'approver_missing');
      expect(admin.count('AccountRestoreRequest'), 0);
    });
  });

  group('audit log', () {
    testWidgets('filters, searches on the device and pages', (tester) async {
      final admin = _Admin();
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const AuditLogScreen(workspaceId: 'ws-1', workspaceName: 'Acme Design'),
      );
      await tester.pumpAndSettle();
      expect(find.text('lee@example.test restored a backup'), findsOneWidget);

      // Page one holds 2 of 5 entries; Show more loads the next page.
      await tester.tap(find.byKey(AuditKeys.more));
      await tester.pumpAndSettle();
      expect(
        find.text('lee@example.test asked to restore a backup'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(AuditKeys.chipMembers));
      await tester.pumpAndSettle();
      expect(admin.input('AccountAuditList')!['kind'], 'member');
      expect(find.text('lee@example.test restored a backup'), findsNothing);
      expect(
        find.text('priya@example.test removed sam@example.test'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(AuditKeys.chipAll));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AuditKeys.search), 'report');
      await tester.pumpAndSettle();
      expect(find.text('lee@example.test restored a backup'), findsOneWidget);
      expect(find.text('kai@example.test joined the workspace'), findsNothing);
    });

    test('a page asked for before the filter changed is dropped', () async {
      final admin = _Admin()..auditGate = Completer<void>();
      final container = _container(admin);
      addTearDown(container.dispose);
      final provider = auditLogProvider('ws-1');
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      final log = container.read(provider.notifier);
      final more = log.loadMore();
      await log.setKind('member');
      admin.auditGate!.complete();
      await more;

      expect(container.read(provider).value!.entries.map((e) => e.kind), [
        'member',
        'member',
      ]);
    });

    testWidgets('a role without the right has no audit row', (tester) async {
      final admin = _Admin(role: 'member');
      final container = _container(admin);
      addTearDown(container.dispose);
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));
      await tester.pumpAndSettle();
      expect(find.byKey(WorkspacePageKeys.audit), findsNothing);
      expect(admin.count('AccountAuditList'), 0);
    });
  });

  group('always-on team device', () {
    testWidgets('shows the daemon and sign-in commands', (tester) async {
      final container = _container(_Admin());
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const TeamDeviceScreen(workspaceName: 'Acme Design'),
      );
      expect(find.text('syncter daemon --headless'), findsOneWidget);
      expect(
        find.text('syncter account sign-in --email <email> --password-stdin'),
        findsOneWidget,
      );
    });
  });

  group('layout', () {
    for (final width in [360.0, 1280.0]) {
      testWidgets(
        'roles, policies, audit and team device fit at ${width.toInt()} wide',
        (tester) async {
          final pages = <Widget>[
            const RolesScreen(workspaceId: 'ws-1'),
            const PoliciesScreen(workspaceId: 'ws-1'),
            const AuditLogScreen(workspaceId: 'ws-1', workspaceName: 'Acme'),
            const TeamDeviceScreen(workspaceName: 'Acme'),
          ];
          for (final page in pages) {
            final container = _container(_Admin());
            addTearDown(container.dispose);
            await _pump(tester, container, page, size: Size(width, 800));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$page');
          }
        },
      );
    }
  });
}
