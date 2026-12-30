import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_select_field.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/backup_list_cleaner.dart';
import 'package:syncter/src/features/account/application/opened_invites.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_space_store.dart';
import 'package:syncter/src/features/account/presentation/members_screens.dart';
import 'package:syncter/src/features/account/presentation/space_sheets.dart';
import 'package:syncter/src/features/account/presentation/team_join_screens.dart';
import 'package:syncter/src/features/account/presentation/workspace_page.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/settings/presentation/two_step_screen.dart';

import '../../../support/hold.dart';

/// A fake engine. Answers workspace exports from the fixture below and
/// records every call.
class _Engine {
  _Engine({
    this.role = 'owner',
    this.workspaces = const [],
    this.waitingForTeam = false,
  });

  String role;
  List<Map<String, dynamic>> workspaces;
  bool waitingForTeam;
  String? inviteError;
  String? acceptError;
  String? renameError;
  bool failList = false;
  bool failMembers = false;
  String joinStatus = 'active';
  List<Map<String, dynamic>> invites = const [];

  final List<(String, Map<String, dynamic>)> calls = [];

  Map<String, dynamic>? input(String export) {
    for (final c in calls.reversed) {
      if (c.$1 == export) return c.$2;
    }
    return null;
  }

  List<String> exports() => [for (final c in calls) c.$1];

  static final _members = <String, List<Map<String, dynamic>>>{
    'ws-1': [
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
        'userId': 'u-3',
        'email': 'ana@example.test',
        'role': 'member',
        'roleName': 'Member',
        'status': 'invited',
      },
      {
        'userId': 'u-4',
        'email': 'kai@example.test',
        'role': 'member',
        'roleName': 'Member',
        'status': 'pending_approval',
      },
    ],
  };

  static final _soloMembers = <String, List<Map<String, dynamic>>>{
    'ws-solo': [
      {
        'userId': 'u-9',
        'email': 'me@example.test',
        'role': 'owner',
        'roleName': 'Owner',
        'status': 'active',
      },
    ],
  };

  static const _roles = {
    'presets': [
      {
        'id': 'owner',
        'name': 'Owner',
        'permissions': [
          'create_backup',
          'restore',
          'manage_members',
          'manage_roles',
          'rename_workspace',
        ],
      },
      {
        'id': 'admin',
        'name': 'Admin',
        'permissions': ['create_backup', 'restore', 'manage_members'],
      },
      {
        'id': 'member',
        'name': 'Member',
        'permissions': ['create_backup', 'restore'],
      },
      {
        'id': 'restore_only',
        'name': 'Restore only',
        'permissions': ['restore'],
      },
    ],
    'custom': [
      {
        'id': 'ops',
        'name': 'Backup operator',
        'permissions': ['create_backup'],
      },
    ],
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
    Map<String, dynamic> fail(String code) => {
      'success': false,
      'exit_code': 1,
      'error': code,
      'code': code,
    };
    switch (export) {
      case 'AccountWorkspaceList':
        if (failList) return fail('');
        return ok({
          'workspaces': [
            for (final w in workspaces)
              {
                ...w,
                'role': w['role'] ?? role,
                'waitingForTeam': waitingForTeam && w['id'] == 'ws-1',
              },
          ],
        });
      case 'AccountWorkspaceCreate':
        return ok({
          'workspace': {
            'id': 'ws-new',
            'name': input['name'],
            'role': 'owner',
            'roleName': 'Owner',
            'status': 'active',
          },
        });
      case 'AccountWorkspaceMembers':
        if (failMembers) return fail('');
        return ok({
          'members':
              _members[input['workspaceId']] ??
              _soloMembers[input['workspaceId']] ??
              const [],
        });
      case 'AccountWorkspaceRoles':
        return ok(_roles);
      case 'AccountWorkspaceInvites':
        return ok({'invites': invites});
      case 'AccountWorkspaceInviteEmail':
        if (inviteError != null) return fail(inviteError!);
        return ok({
          'invite': {
            'id': 'inv-1',
            'kind': 'email',
            'email': input['email'],
            'role': input['role'],
            'roleName': 'Member',
            'expiresAt': '2030-01-01T00:00:00Z',
            'expired': false,
          },
          'emailSent': true,
          'memberStatus': 'invited',
        });
      case 'AccountWorkspaceInviteLink':
        invites = [
          ...invites,
          {
            'id': 'link-new',
            'kind': 'link',
            'role': input['role'],
            'roleName': 'Member',
            'expiresAt': '2031-01-01T00:00:00Z',
            'expired': false,
          },
        ];
        return ok({'token': 'secret-token-123'});
      case 'AccountWorkspaceRename':
        if (renameError != null) return fail(renameError!);
        workspaces = [
          for (final w in workspaces)
            w['id'] == input['workspaceId'] ? {...w, 'name': input['name']} : w,
        ];
        return ok({'workspace': workspaces.first});
      case 'AccountWorkspaceAccept':
        if (acceptError != null) return fail(acceptError!);
        return ok({
          'workspace': {
            'id': 'ws-1',
            'name': 'Acme Design',
            'status': joinStatus,
          },
        });
      case 'AccountWorkspaceRemoveMember':
        return ok({
          'success': true,
          'keyChangeNeeded': true,
          'inviteLinksTurnedOff': 1,
        });
      case 'AccountWorkspaceRevokeInvite':
      case 'AccountWorkspaceApproveMember':
      case 'AccountWorkspaceLeave':
      case 'AccountWorkspaceDelete':
        return ok({'success': true});
    }
    return ok();
  }
}

class _RecordingCleaner implements BackupListCleaner {
  final forgotten = <String>[];

  @override
  Future<List<String>> backupsOf(String workspaceId) async => [
    '$workspaceId-backup',
  ];

  @override
  Future<void> forget(Iterable<String> backupIds) async =>
      forgotten.addAll(backupIds);

  @override
  Future<void> forgetWithoutKeys() async {}
}

EngineAccountStatus _status({bool signedIn = true}) => EngineAccountStatus(
  vaultOpen: true,
  signedIn: signedIn,
  email: 'me@example.test',
  emailVerified: true,
  bundleOpen: true,
  setupPending: false,
  mfaPending: false,
  recoveryKeyUnconfirmed: false,
);

ProviderContainer _container(
  _Engine engine, {
  AppDatabase? database,
  bool signedIn = true,
  List<Override> extra = const [],
}) {
  return ProviderContainer(
    overrides: [
      ...extra,
      appDatabaseProvider.overrideWithValue(
        database ?? AppDatabase.test(NativeDatabase.memory()),
      ),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
      engineAccountStatusProvider.overrideWith(
        (ref) async => _status(signedIn: signedIn),
      ),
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
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

const _acme = {
  'id': 'ws-1',
  'name': 'Acme Design',
  'roleName': 'Admin',
  'status': 'active',
  'keyGeneration': 1,
  'keyChangeNeeded': false,
};

const _family = {
  'id': 'ws-2',
  'name': 'Family',
  'roleName': 'Member',
  'status': 'active',
  'keyGeneration': 1,
  'keyChangeNeeded': false,
};

void main() {
  group('space switcher', () {
    testWidgets('lists Personal and workspaces with role and count', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme, _family]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const _SwitcherHost());
      await tester.tap(find.byKey(const ValueKey('sheet.open')));
      await tester.pumpAndSettle();

      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('Acme Design'), findsOneWidget);
      expect(find.text('Family'), findsOneWidget);
      expect(find.text('New workspace'), findsOneWidget);
      expect(find.text('Current'), findsOneWidget);
      expect(find.text('Admin · 2 members'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('picking a workspace is remembered on this device', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme, _family]);
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final container = _container(engine, database: database);
      addTearDown(container.dispose);
      await _pump(tester, container, const _SwitcherHost());
      await tester.tap(find.byKey(const ValueKey('sheet.open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(SpaceKeys.workspace('ws-2')));
      await tester.pumpAndSettle();

      expect(container.read(activeSpaceProvider), 'ws-2');
      expect(await WorkspaceSpaceStore(database).read(), 'ws-2');
    });

    testWidgets('signed out lists Personal only and no new workspace', (
      tester,
    ) async {
      final engine = _Engine();
      final container = _container(engine, signedIn: false);
      addTearDown(container.dispose);
      await _pump(tester, container, const _SwitcherHost());
      await tester.tap(find.byKey(const ValueKey('sheet.open')));
      await tester.pumpAndSettle();

      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('New workspace'), findsNothing);
      expect(engine.exports(), isNot(contains('AccountWorkspaceList')));
    });

    testWidgets('new workspace sheet creates and selects it', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const _SwitcherHost());
      await tester.tap(find.byKey(const ValueKey('sheet.open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(SpaceKeys.newWorkspace));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SpaceKeys.name), 'Studio');
      await tester.tap(find.byKey(SpaceKeys.create));
      await tester.pumpAndSettle();

      expect(engine.input('AccountWorkspaceCreate'), {'name': 'Studio'});
      expect(container.read(activeSpaceProvider), 'ws-new');
    });
  });

  group('members and invites', () {
    testWidgets('lists people, invited rows and the invite actions', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      expect(find.text('priya@example.test'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.text('Invited · waiting'), findsOneWidget);
      expect(find.byKey(MemberKeys.invite), findsOneWidget);
      expect(find.text('Pending approvals'), findsOneWidget);
    });

    testWidgets('a role without manage_members offers no invite', (
      tester,
    ) async {
      final engine = _Engine(role: 'restore_only', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      expect(find.byKey(MemberKeys.invite), findsNothing);
      expect(find.text('Pending approvals'), findsNothing);
    });

    testWidgets('invite by email sends the role and shows a bad address', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.byKey(MemberKeys.invite));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(MemberKeys.email), 'new@example.test');
      await tester.tap(find.byKey(MemberKeys.send));
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceInviteEmail'), {
        'workspaceId': 'ws-1',
        'email': 'new@example.test',
        'role': 'member',
      });
    });

    testWidgets('an invite can give a custom role', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.byKey(MemberKeys.invite));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(MemberKeys.email), 'new@example.test');
      await tester.tap(find.byType(ToneSelectField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Backup operator').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MemberKeys.send));
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceInviteEmail')?['role'], 'ops');
    });

    testWidgets('copying the invite link again gives the same link', (
      tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            ..setMockMethodCallHandler(
              SystemChannels.platform,
              (call) async => null,
            );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));
      Future<void> open() async {
        await tester.tap(find.byKey(MemberKeys.linkToggle).first);
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.byKey(MemberKeys.linkToggle).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MemberKeys.copyLink));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(MemberKeys.copyLink), findsNothing);

      await open();
      await tester.tap(find.byKey(MemberKeys.copyLink));
      await tester.pumpAndSettle();
      expect(
        engine.exports().where((e) => e == 'AccountWorkspaceInviteLink'),
        hasLength(1),
      );
    });

    testWidgets('a refused email shows its text in the sheet', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme])
        ..inviteError = 'email_invalid';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.byKey(MemberKeys.invite));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(MemberKeys.email), 'nope');
      await tester.tap(find.byKey(MemberKeys.send));
      await tester.pumpAndSettle();

      expect(find.text('Enter a valid email address.'), findsOneWidget);
    });

    testWidgets('invite link on shows a masked link and never the token', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.byKey(MemberKeys.linkToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MemberKeys.linkToggle).last);
      await tester.pumpAndSettle();
      expect(engine.exports(), contains('AccountWorkspaceInviteLink'));
      expect(
        find.byKey(const ValueKey('account.invite-link.masked')),
        findsOneWidget,
      );
      expect(find.textContaining('secret-token-123'), findsNothing);
    });

    testWidgets('decline removes the waiting person', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        PendingApprovalsScreen(workspaceId: 'ws-1'),
      );

      await tester.tap(find.byKey(const ValueKey('account.decline.u-4')));
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceRemoveMember'), {
        'workspaceId': 'ws-1',
        'userId': 'u-4',
      });
    });

    testWidgets('invite link off revokes the link and copy sends it', (
      tester,
    ) async {
      final copied = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final engine = _Engine(role: 'admin', workspaces: [_acme])
        ..invites = [
          {
            'id': 'link-1',
            'kind': 'link',
            'role': 'member',
            'roleName': 'Member',
            'expiresAt': '2030-01-01T00:00:00Z',
            'expired': false,
          },
        ];
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.byKey(MemberKeys.linkToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MemberKeys.linkToggle).last);
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceRevokeInvite'), {
        'workspaceId': 'ws-1',
        'inviteId': 'link-1',
      });

      await tester.tap(find.byKey(MemberKeys.copyLink));
      await tester.pumpAndSettle();
      expect(copied.single, endsWith('/invite/secret-token-123'));
      expect(copied.single, startsWith('https://server.test/invite/'));
    });

    testWidgets('approve and decline answer the engine', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        PendingApprovalsScreen(workspaceId: 'ws-1'),
      );

      expect(find.text('kai@example.test'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('account.approve.u-4')));
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceApproveMember'), {
        'workspaceId': 'ws-1',
        'userId': 'u-4',
      });
    });
  });

  group('joining', () {
    test('reads the token from the invite address only', () {
      expect(
        inviteTokenOf(Uri.parse('https://sync.test/invite/tok-1')),
        'tok-1',
      );
      expect(inviteTokenOf(Uri.parse('https://sync.test/invite/')), isNull);
      expect(inviteTokenOf(Uri.parse('https://sync.test/files/x')), isNull);
    });

    testWidgets('signed out asks to sign in and does not accept', (
      tester,
    ) async {
      final engine = _Engine();
      final container = _container(engine, signedIn: false);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));

      expect(find.byKey(JoinKeys.signIn), findsOneWidget);
      expect(engine.exports(), isNot(contains('AccountWorkspaceAccept')));
    });

    testWidgets('a used link gets its own text', (tester) async {
      final engine = _Engine()..acceptError = 'invite_not_found';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));

      expect(
        find.text(
          'This invite was already used or turned off. Ask for a new one.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('an expired link gets its own text', (tester) async {
      final engine = _Engine()..acceptError = 'invite_expired';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));

      expect(
        find.text('This invite has expired. Ask for a new one.'),
        findsOneWidget,
      );
    });

    testWidgets('a joined link shows the waiting screen', (tester) async {
      final engine = _Engine(workspaces: [_acme], waitingForTeam: true);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));

      expect(find.text('Waiting for your team'), findsOneWidget);
      expect(engine.input('AccountWorkspaceAccept'), {'token': 'tok-1'});
    });
  });

  group('ways on after a refusal', () {
    testWidgets('no connection offers another try', (tester) async {
      final engine = _Engine(workspaces: [_acme])..acceptError = 'http_error';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));
      engine.acceptError = null;
      await tester.tap(find.text('TRY AGAIN'));
      await tester.pumpAndSettle();
      expect(find.text('Team backups ready'), findsOneWidget);
    });

    testWidgets('a member of the workspace gets to it', (tester) async {
      final engine = _Engine(workspaces: [_acme])
        ..acceptError = 'already_member';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));
      await tester.tap(find.byKey(JoinKeys.workspaces));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SpaceKeys.workspace('ws-1')));
      await tester.pumpAndSettle();
      expect(container.read(activeSpaceProvider), 'ws-1');
    });

    testWidgets('two-step verification is one tap away', (tester) async {
      final engine = _Engine()..acceptError = 'two_factor_required';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const JoinInviteScreen(token: 'tok-1'));
      await tester.tap(find.byKey(JoinKeys.twoStep));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TwoStepScreen), findsOneWidget);
    });

    testWidgets('a workspace that is gone says so and closes', (tester) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      for (final page in const [
        TeamWaitScreen(workspaceId: 'ws-1'),
        WorkspacePage(workspaceId: 'ws-1'),
      ]) {
        await _pump(tester, container, page);
        expect(find.text('DONE'), findsOneWidget, reason: '$page');
      }
    });

    testWidgets('a list that did not load can load again', (tester) async {
      for (final page in const [
        TeamWaitScreen(workspaceId: 'ws-1'),
        WorkspacePage(workspaceId: 'ws-1'),
      ]) {
        final engine = _Engine(workspaces: [_acme])..failList = true;
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(tester, container, page);
        engine.failList = false;
        await tester.tap(find.text('TRY AGAIN'));
        await tester.pumpAndSettle();
        expect(find.text('Acme Design'), findsWidgets, reason: '$page');
      }
    });

    testWidgets('a workspace that needs two-step verification keeps its row', (
      tester,
    ) async {
      final engine = _Engine(
        workspaces: [
          {..._acme, 'twoFactorRequired': true},
          _family,
        ],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const _SwitcherHost());
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Family'), findsOneWidget);
      expect(find.text('Turn on two-step verification'), findsOneWidget);
      await tester.tap(find.byKey(SpaceKeys.workspace('ws-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(JoinKeys.twoStep), findsOneWidget);
    });

    testWidgets('the new states fit 320 px and larger text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final cases = <(_Engine, Widget)>[
        (_Engine(), const TeamWaitScreen(workspaceId: 'ws-1')),
        (
          _Engine(
            workspaces: [
              {..._acme, 'twoFactorRequired': true},
            ],
          ),
          const TeamWaitScreen(workspaceId: 'ws-1'),
        ),
        (
          _Engine(
            workspaces: [
              {..._acme, 'twoFactorRequired': true},
            ],
          ),
          const WorkspacePage(workspaceId: 'ws-1'),
        ),
        (
          _Engine(
            workspaces: [
              {..._acme, 'keyChangeNeeded': true},
            ],
          )..failMembers = true,
          const WorkspacePage(workspaceId: 'ws-1'),
        ),
        (
          _Engine()..acceptError = 'already_member',
          const JoinInviteScreen(token: 't'),
        ),
        (
          _Engine()..acceptError = 'two_factor_required',
          const JoinInviteScreen(token: 't'),
        ),
      ];
      for (final (engine, page) in cases) {
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(tester, container, page, size: const Size(320, 640));
        expect(tester.takeException(), isNull, reason: '$page');
      }
    });
  });

  group('waiting and ready', () {
    testWidgets('ready once the team key arrives', (tester) async {
      final engine = _Engine(workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const TeamWaitScreen(workspaceId: 'ws-1'));

      expect(find.text('Team backups ready'), findsOneWidget);
      expect(find.text('OPEN ACME DESIGN'), findsOneWidget);
    });
  });

  group('remove, leave and delete', () {
    testWidgets('removing a member asks, then calls the engine', (
      tester,
    ) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const MembersScreen(workspaceId: 'ws-1'));

      await tester.tap(find.text('sam@example.test'));
      await tester.pumpAndSettle();
      expect(find.text('Remove sam@example.test?'), findsOneWidget);
      expect(find.text('Team key changes'), findsOneWidget);
      await tester.tap(find.byKey(MemberKeys.remove));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(engine.input('AccountWorkspaceRemoveMember'), {
        'workspaceId': 'ws-1',
        'userId': 'u-2',
      });
      expect(find.textContaining('Invite links are off now.'), findsOneWidget);
    });

    testWidgets('a member can leave, and the space goes back to Personal', (
      tester,
    ) async {
      final engine = _Engine(role: 'member', workspaces: [_acme]);
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final container = _container(
        engine,
        database: database,
        extra: [
          backupListCleanerProvider.overrideWithValue(_RecordingCleaner()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(activeSpaceProvider.notifier).select('ws-1');
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));

      expect(find.byKey(WorkspacePageKeys.delete), findsNothing);
      await tester.tap(find.byKey(WorkspacePageKeys.leave));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(WorkspacePageKeys.confirm));
      await tester.pumpAndSettle();

      expect(engine.input('AccountWorkspaceLeave'), {'workspaceId': 'ws-1'});
      expect(container.read(activeSpaceProvider), '');
    });

    testWidgets('its backups leave the list with the workspace', (
      tester,
    ) async {
      final engine = _Engine(role: 'member', workspaces: [_acme]);
      final cleaner = _RecordingCleaner();
      final container = _container(
        engine,
        extra: [backupListCleanerProvider.overrideWithValue(cleaner)],
      );
      addTearDown(container.dispose);
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));
      await tester.tap(find.byKey(WorkspacePageKeys.leave));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(WorkspacePageKeys.confirm));
      await tester.pumpAndSettle();
      expect(cleaner.forgotten, ['ws-1-backup']);
    });

    testWidgets('the owner renames the workspace', (tester) async {
      final engine = _Engine(workspaces: [_acme])
        ..renameError = 'workspace_name_invalid';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(WorkspacePageKeys.rename));
      await tester.tap(find.byKey(WorkspacePageKeys.rename));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SpaceKeys.name), 'Acme Studio');
      await tester.tap(find.byKey(SpaceKeys.create));
      await tester.pumpAndSettle();
      expect(find.text('Use 1 to 64 characters for the name.'), findsOneWidget);

      engine.renameError = null;
      await tester.tap(find.byKey(SpaceKeys.create));
      await tester.pumpAndSettle();
      expect(engine.input('AccountWorkspaceRename'), {
        'workspaceId': 'ws-1',
        'name': 'Acme Studio',
      });
      expect(find.text('Acme Studio'), findsOneWidget);
    });

    testWidgets('a role without the right cannot rename', (tester) async {
      final engine = _Engine(role: 'member', workspaces: [_acme]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const WorkspacePage(workspaceId: 'ws-1'));
      await tester.pumpAndSettle();
      expect(find.byKey(WorkspacePageKeys.rename), findsNothing);
    });

    testWidgets('no delete while the member list is unknown', (tester) async {
      final solo = {..._acme, 'id': 'ws-solo', 'name': 'Solo'};
      final engine = _Engine(role: 'owner', workspaces: [solo])
        ..failMembers = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const WorkspacePage(workspaceId: 'ws-solo'),
      );
      expect(find.byKey(WorkspacePageKeys.delete), findsNothing);
      expect(find.byKey(WorkspacePageKeys.handOver), findsNothing);
      engine.failMembers = false;
      await tester.ensureVisible(find.text('TRY AGAIN'));
      await tester.tap(find.text('TRY AGAIN'));
      await tester.pumpAndSettle();
      expect(find.byKey(WorkspacePageKeys.delete), findsOneWidget);
    });

    testWidgets('a team key that did not change yet is named', (tester) async {
      final changed = {..._acme, 'keyChangeNeeded': true};
      for (final (role, shown) in [('admin', true), ('member', false)]) {
        final container = _container(
          _Engine(role: role, workspaces: [changed]),
        );
        addTearDown(container.dispose);
        await _pump(
          tester,
          container,
          const WorkspacePage(workspaceId: 'ws-1'),
        );
        expect(
          find.byKey(WorkspacePageKeys.keyChange),
          shown ? findsOneWidget : findsNothing,
          reason: role,
        );
      }
    });

    testWidgets('an owner alone can delete the workspace', (tester) async {
      final solo = {..._acme, 'id': 'ws-solo', 'name': 'Solo'};
      final engine = _Engine(role: 'owner', workspaces: [solo]);
      final container = _container(
        engine,
        extra: [
          backupListCleanerProvider.overrideWithValue(_RecordingCleaner()),
        ],
      );
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const WorkspacePage(workspaceId: 'ws-solo'),
      );

      await tester.tap(find.byKey(WorkspacePageKeys.delete));
      await tester.pumpAndSettle();
      await holdToConfirm(tester);
      await tester.pumpAndSettle();

      expect(engine.input('AccountWorkspaceDelete'), {
        'workspaceId': 'ws-solo',
      });
    });
  });

  group('layout', () {
    testWidgets('space switcher at 360 wide has no overflow', (tester) async {
      final engine = _Engine(role: 'admin', workspaces: [_acme, _family]);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const _SwitcherHost(),
        size: const Size(360, 800),
      );
      await tester.tap(find.byKey(const ValueKey('sheet.open')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final width in [360.0, 1280.0]) {
      testWidgets('members page at ${width.toInt()} wide has no overflow', (
        tester,
      ) async {
        final engine = _Engine(role: 'admin', workspaces: [_acme]);
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(
          tester,
          container,
          const MembersScreen(workspaceId: 'ws-1'),
          size: Size(width, 800),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}

/// A plain page with a button that opens the space switcher.
class _SwitcherHost extends StatelessWidget {
  const _SwitcherHost();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('sheet.open'),
          onPressed: () => showSpaceSwitcherSheet(context),
          child: const Text('Open'),
        ),
      ),
    );
  }
}
