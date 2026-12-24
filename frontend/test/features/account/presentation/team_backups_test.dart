import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/widgets/command_palette.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/company_sign_in_screen.dart';
import 'package:syncter/src/features/account/presentation/new_backup_palette.dart';
import 'package:syncter/src/features/account/presentation/policies_screens.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/features/account/presentation/roles_screens.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

/// A fake engine for the team-backup screens. Every call is recorded.
class _Engine {
  _Engine({this.role = 'owner', this.waiting = false});

  String role;
  bool waiting;
  bool requireApproval = true;
  String requestStatus = 'pending';
  bool useExpired = false;
  bool verifyFails = false;
  String? domainAddError;
  bool ssoSaved = false;
  bool ssoSaveFails = false;

  /// Saving company sign-in waits here.
  Completer<void>? ssoSaveGate;
  bool ssoRequire = false;
  final List<String> domains = [];
  final Set<String> verified = {};
  final List<(String, Map<String, dynamic>)> calls = [];

  Map<String, dynamic>? input(String export) {
    for (final c in calls.reversed) {
      if (c.$1 == export) return c.$2;
    }
    return null;
  }

  int count(String export) => calls.where((c) => c.$1 == export).length;

  static const _presets = [
    {
      'id': 'owner',
      'name': 'Owner',
      'permissions': [
        'create_backup',
        'restore',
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
        'restore',
        'manage_members',
        'manage_roles',
        'manage_policies',
        'view_audit_log',
      ],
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
  ];

  static final _policies = <String, dynamic>{
    'require2FA': false,
    'whoCanDelete': 'members',
    'retentionLockDays': 0,
    'auditLog': true,
    'sharing': 'public',
    'allowedStorageTypes': <String>[],
    'restoreApproval': {
      'required': true,
      'approverIds': ['u-1'],
      'lifetime': '24h',
    },
    'devices': {'limit': 0, 'adminApproval': false, 'signInDays': 0},
    'blockWebApp': false,
    'teamKeyMode': 'company_sign_in',
    'ssoAutoJoin': 'approve_once',
  };

  Map<String, dynamic> _sso() => {
    'issuer': 'https://acme.okta.com',
    'clientId': 'syncter-acme',
    'clientSecretSet': ssoSaved,
    'requireSignIn': ssoRequire,
    'redirectUri': 'https://sync.example.test/api/v1/accounts/sso/callback',
  };

  Map<String, dynamic> _domain(String name) => {
    'domain': name,
    'verified': verified.contains(name),
    'dnsName': '_syncter-verify.$name',
    'dnsValue': 'syncter-verify=tok-1',
  };

  Map<String, dynamic> _request(String status) => {
    'id': 'rq-1',
    'backupId': 'b-1',
    'kind': 'restore',
    'status': status,
    'requesterUserId': 'u-3',
    'requesterEmail': 'lee@example.test',
    'requestedAt': DateTime(2026, 12, 22).toIso8601String(),
    'lifetime': '24h',
    'consumed': false,
    'scope': 'copy_out',
    'details': <String, dynamic>{},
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
    Map<String, dynamic> fail(String code, String message) => {
      'success': false,
      'exit_code': 1,
      'code': code,
      'error': message,
    };
    switch (export) {
      case 'AccountWorkspaceList':
        return ok({
          'workspaces': [
            {
              'id': 'ws-1',
              'name': 'Acme Design',
              'role': role,
              'roleName': role,
              'status': 'active',
              'keyGeneration': 1,
              'keyChangeNeeded': false,
              'waitingForTeam': waiting,
            },
          ],
        });
      case 'AccountWorkspaceRoles':
        return ok({'presets': _presets, 'custom': <Object>[]});
      case 'AccountWorkspacePolicies':
        return ok({'policies': _policies});
      case 'AccountWorkspaceSSOGet':
        return ok({'sso': ssoSaved ? _sso() : null});
      case 'AccountWorkspaceSSOSave':
        await ssoSaveGate?.future;
        if (ssoSaveFails) {
          return fail('client_secret_required', 'Enter the client secret.');
        }
        ssoSaved = true;
        ssoRequire = input['requireSignIn'] == true;
        return ok({'sso': _sso()});
      case 'AccountWorkspaceSSODelete':
        ssoSaved = false;
        return ok({'success': true});
      case 'AccountWorkspaceDomains':
        return ok({
          'domains': [for (final d in domains) _domain(d)],
        });
      case 'AccountWorkspaceDomainAdd':
        if (domainAddError case final code?) return fail(code, 'Refused.');
        domains.add(input['domain'] as String);
        return ok({'domain': _domain(input['domain'] as String)});
      case 'AccountWorkspaceDomainVerify':
        if (verifyFails) {
          return fail(
            'domain_not_verified',
            'The TXT record was not found yet.',
          );
        }
        verified.add(input['domain'] as String);
        return ok({'domain': _domain(input['domain'] as String)});
      case 'AccountWorkspaceDomainRemove':
        domains.remove(input['domain']);
        return ok({'success': true});
      case 'AccountRestoreApprovers':
        return ok({
          'required': requireApproval,
          'approvers': requireApproval
              ? [
                  {'userId': 'u-1', 'email': 'priya@example.test'},
                ]
              : <Object>[],
        });
      case 'AccountRestoreRequest':
        return ok({'request': _request('pending')});
      case 'AccountRestoreStatus':
        return ok({'request': _request(requestStatus)});
      case 'AccountRestoreUse':
        if (useExpired) {
          return fail('grant_expired', 'The approval ran out.');
        }
        return ok({'request': _request('approved')});
    }
    return ok();
  }
}

/// Space this device shows, fixed for a test.
class _FixedSpace extends ActiveSpace {
  _FixedSpace(this._id);

  final String _id;

  @override
  String build() => _id;
}

/// Records the device storage calls the team-backup flow makes.
class _Ffi implements FFIRepository {
  _Ffi({this.backupRows = const []});

  final List<Map<String, dynamic>> backupRows;
  final List<String> methods = [];
  final Map<String, String> loginSpace = {};
  final Map<String, Map<String, dynamic>> settingsByBackup = {};

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => backupRows;

  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async => const DirectoryEntriesResult(
    treeId: 'tree-1',
    entries: [
      {
        'name': 'photo.jpg',
        'type': 'file',
        'size': 2800,
        'mtime': '2026-12-11T09:41:00Z',
        '_parent_tree_id': 'tree-1',
      },
    ],
  );

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async => '/device/cache/photo.jpg';

  @override
  Future<Map<String, dynamic>> getExtractProgress() async => {'active': true};

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {
    methods.add('registerRemoteFromLogin');
    loginSpace[remoteName] = workspaceId;
  }

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {
    methods.add('putBackupSettings');
    settingsByBackup[backupId] = settings;
  }

  @override
  Future<void> initRepository(
    String remote,
    String path,
    String backupId,
  ) async {
    methods.add('initRepository');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Keeps the saved backup rows in memory; the real store needs secure storage.
class _Configs implements RepositoryConfigService {
  final List<RepositoryConfig> saved = [];

  @override
  Future<void> addRepository(RepositoryConfig repo) async => saved.add(repo);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

ProviderContainer _container(
  _Engine engine, {
  String space = 'ws-1',
  _Ffi? ffi,
  AppDatabase? db,
  List<Override> extra = const [],
}) {
  final database = db ?? AppDatabase.test(NativeDatabase.memory());
  return ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      connectionServiceProvider.overrideWithValue(ConnectionService(database)),
      activeSpaceProvider.overrideWith(() => _FixedSpace(space)),
      ffiRepositoryProvider.overrideWithValue(ffi ?? _Ffi()),
      repositoryConfigServiceProvider.overrideWithValue(_Configs()),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
      engineAccountStatusProvider.overrideWith(
        (ref) async => const EngineAccountStatus(
          vaultOpen: true,
          signedIn: true,
          email: 'me@example.test',
          emailVerified: true,
          bundleOpen: true,
          setupPending: false,
          mfaPending: false,
          recoveryKeyUnconfirmed: false,
        ),
      ),
      syncServerUrlProvider.overrideWith((ref) async => 'https://server.test'),
      ...extra,
    ],
  );
}

/// Scrolls [finder] into view, then taps it.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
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

/// A button that runs the copy-out approval gate and keeps its answer.
class _CopyHost extends ConsumerWidget {
  const _CopyHost({required this.backupId, required this.answers});

  final String backupId;
  final List<bool> answers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('copy.open'),
          onPressed: () async {
            final ok = await requireCopyOutApproval(
              context,
              ref,
              backupId: backupId,
              backupName: 'Design 2026',
              paths: const ['Photos/a.jpg'],
            );
            answers.add(ok);
          },
          child: const Text('Open'),
        ),
      ),
    );
  }
}

/// Opens the Change role sheet for a member with the given role.
class _RoleHost extends ConsumerWidget {
  const _RoleHost({required this.roles});

  final WorkspaceRoles roles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('role.open'),
          onPressed: () => showChangeRoleSheet(
            context,
            ref: ref,
            workspaceId: 'ws-1',
            workspaceName: 'Acme Design',
            member: const AccountMember(
              userId: 'u-2',
              email: 'sam@example.test',
              role: 'Admin',
              status: 'active',
              roleKey: 'admin',
            ),
            roles: roles,
          ),
          child: const Text('Open'),
        ),
      ),
    );
  }
}

const _workspaceRoles = {'presets': _Engine._presets, 'custom': <Object>[]};

/// Opens the set-up form from the saved overview's provider row.
Future<void> _openForm(WidgetTester tester) async {
  await _tap(tester, find.byKey(CompanySignInKeys.providerRow));
  await tester.pumpAndSettle();
}

/// True when the screen offers a New backup action, by label or tooltip.
bool _offersNewBackup(WidgetTester tester) =>
    tester.any(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').toLowerCase() == 'new backup',
      ),
    ) ||
    tester.any(find.byTooltip('New backup'));

void main() {
  group('new backup in a workspace space', () {
    Future<bool> canStart(_Engine engine, {String space = 'ws-1'}) async {
      final container = _container(engine, space: space);
      addTearDown(container.dispose);
      return container.read(canStartBackupInSpaceProvider.future);
    }

    test('a role with create_backup may start a backup', () async {
      expect(await canStart(_Engine()), isTrue);
    });

    test('a role without create_backup may not', () async {
      expect(await canStart(_Engine(role: 'restore_only')), isFalse);
    });

    test('a workspace waiting for the team key offers no backup', () async {
      expect(await canStart(_Engine(waiting: true)), isFalse);
    });

    test('Personal always offers a backup', () async {
      expect(await canStart(_Engine(role: 'restore_only'), space: ''), isTrue);
    });
  });

  group('storage in a workspace space', () {
    test(
      'only the connections the workspace backups use are offered',
      () async {
        final db = AppDatabase.test(NativeDatabase.memory());
        final service = ConnectionService(db);
        final now = DateTime(2026, 12, 22);
        await service.addOrUpdateConnection(
          Connection(
            id: 'c-work',
            provider: 's3',
            displayName: 'Team bucket',
            rcloneConfig: jsonEncode({'loginToken': 'tok-work'}),
            createdAt: now,
            updatedAt: now,
          ),
        );
        await service.addOrUpdateConnection(
          Connection(
            id: 'c-own',
            provider: 's3',
            displayName: 'My bucket',
            rcloneConfig: jsonEncode({'loginToken': 'tok-own'}),
            createdAt: now,
            updatedAt: now,
          ),
        );
        final ffi = _Ffi(
          backupRows: [
            {'id': 'b-team', 'workspaceId': 'ws-1', 'connection': 'tok-work'},
            {'id': 'b-own', 'workspaceId': '', 'connection': 'tok-own'},
          ],
        );
        final container = _container(_Engine(), db: db, ffi: ffi);
        addTearDown(container.dispose);

        final offered = await container.read(
          workspaceStorageConnectionsProvider.future,
        );
        expect([for (final c in offered) c.id], ['c-work']);

        final personal = _container(_Engine(), space: '', db: db, ffi: ffi);
        addTearDown(personal.dispose);
        expect(
          await personal.read(workspaceStorageConnectionsProvider.future),
          isEmpty,
        );
        await db.close();
      },
    );

    test('LOGIN_OTHER_SPACE reads in the app style', () {
      final text = uiErrorMessage(
        const FfiException(
          'That login is in another space.',
          code: 'LOGIN_OTHER_SPACE',
        ),
      );
      expect(text, contains('This storage belongs to another space'));
    });

    test('NOT_SIGNED_IN and permission_denied read in the app style', () {
      expect(
        uiErrorMessage(const FfiException('x', code: 'NOT_SIGNED_IN')),
        contains('Sign in to use this workspace'),
      );
      expect(
        uiErrorMessage(const FfiException('x', code: 'permission_denied')),
        contains("Your role doesn't allow that"),
      );
    });
  });

  group('add-backup flow in a workspace', () {
    Future<void> runSetup(_Ffi ffi, String space) async {
      final db = AppDatabase.test(NativeDatabase.memory());
      final container = _container(_Engine(), space: space, ffi: ffi, db: db);
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      final now = DateTime(2026, 12, 22);
      final connection = Connection(
        id: 'c1',
        provider: 's3',
        displayName: 'Team bucket',
        rcloneConfig: jsonEncode({'loginToken': 'tok-1'}),
        createdAt: now,
        updatedAt: now,
      );
      await container
          .read(repositorySetupControllerProvider.notifier)
          .createFromConnection(connection: connection, path: 'Backups');
    }

    test('each call carries the workspace id', () async {
      final ffi = _Ffi();
      await runSetup(ffi, 'ws-1');

      expect(ffi.loginSpace['c1'], 'ws-1');
      final settings = ffi.settingsByBackup.values.single;
      expect(settings['workspaceId'], 'ws-1');
      expect(ffi.methods, contains('initRepository'));
    });

    test('a personal backup names no workspace', () async {
      final ffi = _Ffi();
      await runSetup(ffi, '');

      expect(ffi.loginSpace['c1'], '');
      expect(ffi.settingsByBackup.values.single['workspaceId'], '');
    });
  });

  group('company sign-in', () {
    testWidgets('set-up saves the secret typed only and never shows it back', (
      tester,
    ) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await tester.enterText(
        find.byKey(CompanySignInKeys.issuer),
        'https://acme.okta.com',
      );
      await tester.enterText(
        find.byKey(CompanySignInKeys.clientId),
        'syncter-acme',
      );
      await tester.enterText(
        find.byKey(CompanySignInKeys.clientSecret),
        'secret-value-1',
      );
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(
        engine.input('AccountWorkspaceSSOSave')!['clientSecret'],
        'secret-value-1',
      );
      expect(find.text('secret-value-1'), findsNothing);
      expect(find.text('Saved. Leave empty to keep it.'), findsOneWidget);
    });

    testWidgets('an empty secret field keeps the stored secret', (
      tester,
    ) async {
      final engine = _Engine()..ssoSaved = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(
        engine.input('AccountWorkspaceSSOSave')!.containsKey('clientSecret'),
        isFalse,
      );
    });

    testWidgets('a failed save shows the engine text', (tester) async {
      final engine = _Engine()..ssoSaveFails = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(find.text('Enter the client secret.'), findsOneWidget);
    });

    testWidgets('remove asks first, then deletes the set-up', (tester) async {
      final engine = _Engine()..ssoSaved = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);
      await _tap(tester, find.byKey(CompanySignInKeys.remove));
      await tester.pumpAndSettle();
      expect(engine.count('AccountWorkspaceSSODelete'), 0);
      await tester.tap(find.byKey(CompanySignInKeys.confirmRemove));
      await tester.pumpAndSettle();

      expect(engine.count('AccountWorkspaceSSODelete'), 1);
    });

    testWidgets(
      'once saved, the status card shows only while sign-in is required',
      (tester) async {
        final off = _Engine()..ssoSaved = true;
        final offContainer = _container(off);
        addTearDown(offContainer.dispose);
        await _pump(
          tester,
          offContainer,
          const CompanySignInScreen(workspaceId: 'ws-1'),
        );
        expect(find.byKey(CompanySignInKeys.status), findsNothing);
        expect(find.byKey(CompanySignInKeys.enforce), findsOneWidget);
        expect(find.byKey(CompanySignInKeys.providerRow), findsOneWidget);
        expect(find.text('OIDC'), findsOneWidget);

        final on = _Engine()
          ..ssoSaved = true
          ..ssoRequire = true
          ..domains.add('acme.test');
        final onContainer = _container(on);
        addTearDown(onContainer.dispose);
        await _pump(
          tester,
          onContainer,
          const CompanySignInScreen(workspaceId: 'ws-1'),
        );
        expect(find.byKey(CompanySignInKeys.status), findsOneWidget);
        expect(find.text('Company sign-in is on'), findsOneWidget);
        expect(find.text('Okta · acme.test'), findsOneWidget);
      },
    );

    testWidgets(
      'the enforcement switch saves requireSignIn without the secret',
      (tester) async {
        final engine = _Engine()..ssoSaved = true;
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(
          tester,
          container,
          const CompanySignInScreen(workspaceId: 'ws-1'),
        );
        await _tap(tester, find.byKey(CompanySignInKeys.enforce));
        await tester.pumpAndSettle();

        final saved = engine.input('AccountWorkspaceSSOSave')!;
        expect(saved['requireSignIn'], isTrue);
        expect(saved.containsKey('clientSecret'), isFalse);
      },
    );

    testWidgets('the provider row opens the set-up form', (tester) async {
      final engine = _Engine()..ssoSaved = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      expect(find.byKey(CompanySignInKeys.issuer), findsNothing);
      await _openForm(tester);

      expect(find.byKey(CompanySignInKeys.issuer), findsOneWidget);
      expect(find.byKey(CompanySignInKeys.save), findsOneWidget);
    });

    testWidgets('the provider row lists every domain', (tester) async {
      final engine = _Engine()
        ..ssoSaved = true
        ..domains.addAll(['acme.test', 'b.test']);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );

      expect(find.text('OIDC · acme.test, b.test'), findsOneWidget);
    });

    for (final (name, refusal, message) in [
      ('the domain is still saved', null, null),
      (
        'a domain that was refused is told',
        'domain_invalid',
        'The company domain was not saved',
      ),
    ]) {
      testWidgets('leaving while it saves: $name', (tester) async {
        final engine = _Engine()
          ..ssoSaveGate = Completer<void>()
          ..domainAddError = refusal;
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pump(
          tester,
          container,
          Scaffold(key: rootToastAnchorKey, body: const Text('home')),
        );
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => const CompanySignInScreen(workspaceId: 'ws-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final (key, text) in [
          (CompanySignInKeys.issuer, 'https://acme.okta.com'),
          (CompanySignInKeys.clientId, 'syncter-acme'),
          (CompanySignInKeys.clientSecret, 'secret-for-test'),
          (CompanySignInKeys.domain, 'acme.test'),
        ]) {
          await tester.enterText(find.byKey(key), text);
        }
        await _tap(tester, find.byKey(CompanySignInKeys.save));
        await tester.pump();
        expect(engine.count('AccountWorkspaceSSOSave'), 1);

        navigator.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(CompanySignInScreen), findsNothing);
        engine.ssoSaveGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
        expect(engine.count('AccountWorkspaceDomainAdd'), 1);
        expect(
          find.text('The company domain was not saved'),
          message == null ? findsNothing : findsOneWidget,
        );
        await tester.pumpAndSettle(const Duration(seconds: 1));
      });
    }

    testWidgets('a new domain is added on save and its record shows', (
      tester,
    ) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await tester.enterText(find.byKey(CompanySignInKeys.domain), 'acme.test');
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(engine.input('AccountWorkspaceDomainAdd')!['domain'], 'acme.test');
      expect(find.text('_syncter-verify.acme.test'), findsOneWidget);
      expect(find.text('syncter-verify=tok-1'), findsOneWidget);
      expect(find.byKey(CompanySignInKeys.check('acme.test')), findsOneWidget);
    });

    testWidgets('a record and Check hide once the domain is confirmed', (
      tester,
    ) async {
      final engine = _Engine()
        ..ssoSaved = true
        ..domains.add('acme.test')
        ..verified.add('acme.test');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);

      expect(find.text('_syncter-verify.acme.test'), findsNothing);
      expect(find.byKey(CompanySignInKeys.check('acme.test')), findsNothing);
    });

    testWidgets('a check that passes verifies the domain', (tester) async {
      final engine = _Engine()..domains.add('acme.test');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _tap(tester, find.byKey(CompanySignInKeys.check('acme.test')));
      await tester.pumpAndSettle();

      expect(engine.count('AccountWorkspaceDomainVerify'), 1);
      expect(engine.count('AccountWorkspaceDomains'), greaterThan(1));
      expect(find.byKey(CompanySignInKeys.check('acme.test')), findsNothing);
    });

    testWidgets('a check with no record shows the engine text', (tester) async {
      final engine = _Engine()
        ..domains.add('acme.test')
        ..verifyFails = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _tap(tester, find.byKey(CompanySignInKeys.check('acme.test')));
      await tester.pumpAndSettle();

      expect(find.text('The TXT record was not found yet.'), findsOneWidget);
    });

    testWidgets('a refused new domain keeps the old one', (tester) async {
      final engine = _Engine()
        ..ssoSaved = true
        ..domainAddError = 'domain_taken'
        ..domains.add('acme.test');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);
      await tester.enterText(find.byKey(CompanySignInKeys.domain), 'new.test');
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(engine.count('AccountWorkspaceDomainRemove'), 0);
      expect(engine.domains, ['acme.test']);
    });

    testWidgets('changing the domain adds the new one and removes the old', (
      tester,
    ) async {
      final engine = _Engine()
        ..ssoSaved = true
        ..domains.add('acme.test');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);
      await tester.enterText(find.byKey(CompanySignInKeys.domain), 'new.test');
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(
        engine.input('AccountWorkspaceDomainRemove')!['domain'],
        'acme.test',
      );
      expect(engine.input('AccountWorkspaceDomainAdd')!['domain'], 'new.test');
      expect(engine.domains, ['new.test']);
    });

    testWidgets('clearing the domain removes it', (tester) async {
      final engine = _Engine()
        ..ssoSaved = true
        ..domains.add('acme.test');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(
        tester,
        container,
        const CompanySignInScreen(workspaceId: 'ws-1'),
      );
      await _openForm(tester);
      await tester.enterText(find.byKey(CompanySignInKeys.domain), '');
      await _tap(tester, find.byKey(CompanySignInKeys.save));
      await tester.pumpAndSettle();

      expect(engine.count('AccountWorkspaceDomainAdd'), 0);
      expect(engine.domains, isEmpty);
    });

    testWidgets('the row is only there for the owner', (tester) async {
      final engine = _Engine(role: 'admin');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pump(tester, container, const PoliciesScreen(workspaceId: 'ws-1'));

      expect(find.byKey(PolicyKeys.domainJoin), findsOneWidget);
      expect(find.byKey(PolicyKeys.companySignIn), findsNothing);
    });

    testWidgets('the company sign-in screen fits 360 and 1280 wide', (
      tester,
    ) async {
      for (final width in [360.0, 1280.0]) {
        for (final saved in [false, true]) {
          final engine = _Engine()
            ..ssoSaved = saved
            ..ssoRequire = saved
            ..domains.add('acme.test');
          final container = _container(engine);
          addTearDown(container.dispose);
          await _pump(
            tester,
            container,
            const CompanySignInScreen(workspaceId: 'ws-1'),
            size: Size(width, 900),
          );
          expect(tester.takeException(), isNull, reason: 'width $width');
        }
      }
    });
  });

  group('new backup button in a workspace space', () {
    Future<void> pumpPalette(
      WidgetTester tester, {
      required _Engine engine,
    }) async {
      final container = _container(engine);
      addTearDown(container.dispose);
      await container.read(canStartBackupInSpaceProvider.future);
      await _pump(
        tester,
        container,
        Consumer(
          builder: (context, ref, _) => CommandPalette(
            commands: newBackupPaletteCommands(ref, onInvoke: () {}),
          ),
        ),
      );
    }

    Future<void> pumpDashboard(
      WidgetTester tester, {
      required _Engine engine,
    }) async {
      final container = _container(
        engine,
        extra: [
          repositoriesProvider.overrideWith(
            (ref) async => const <RepositoryConfig>[],
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(canStartBackupInSpaceProvider.future);
      await _pump(
        tester,
        container,
        const DashboardScreen(embedded: true),
        size: const Size(390, 1200),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets(
      'the dashboard shows New backup for a role with create_backup',
      (tester) async {
        await pumpDashboard(tester, engine: _Engine());

        expect(_offersNewBackup(tester), isTrue);
      },
    );

    testWidgets('the dashboard hides New backup for a role without it', (
      tester,
    ) async {
      await pumpDashboard(tester, engine: _Engine(role: 'restore_only'));

      expect(_offersNewBackup(tester), isFalse);
    });

    testWidgets(
      'the dashboard hides New backup while waiting for the team key',
      (tester) async {
        await pumpDashboard(tester, engine: _Engine(waiting: true));

        expect(_offersNewBackup(tester), isFalse);
      },
    );

    testWidgets('the palette lists New backup for a role with create_backup', (
      tester,
    ) async {
      await pumpPalette(tester, engine: _Engine());

      expect(_offersNewBackup(tester), isTrue);
    });

    testWidgets('the palette hides New backup for a role without it', (
      tester,
    ) async {
      await pumpPalette(tester, engine: _Engine(role: 'restore_only'));

      expect(_offersNewBackup(tester), isFalse);
    });

    testWidgets('the palette hides New backup while waiting for the team key', (
      tester,
    ) async {
      await pumpPalette(tester, engine: _Engine(waiting: true));

      expect(_offersNewBackup(tester), isFalse);
    });
  });

  group('share from a workspace backup', () {
    Future<void> pumpBrowser(
      WidgetTester tester,
      _Engine engine, {
      required String workspaceId,
    }) async {
      final ffi = _Ffi(
        backupRows: [
          {'id': 'b-1', 'workspaceId': workspaceId},
        ],
      );
      final container = _container(engine, ffi: ffi);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: const SnapshotBrowserScreen(
              snapshotID: 'snapshot-1',
              snapshotLabel: 'Fri, Dec 11, 6:12 PM',
              repository: RepositoryConfig(
                id: 'b-1',
                name: 'Design 2026',
                path: '/Users/maa/Backups',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('a workspace backup asks for copy_out approval first', (
      tester,
    ) async {
      final engine = _Engine();
      await pumpBrowser(tester, engine, workspaceId: 'ws-1');

      await tester.tap(find.byTooltip('More actions for photo.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();

      expect(
        find.text('Ask an admin to approve copying these items out.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();

      final details = engine.input('AccountRestoreRequest')!['details'] as Map;
      expect(details['scope'], 'copy_out');
      expect(details['backupId'], 'b-1');
    });

    testWidgets('a personal backup never asks', (tester) async {
      final engine = _Engine();
      await pumpBrowser(tester, engine, workspaceId: '');

      await tester.tap(find.byTooltip('More actions for photo.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pump(const Duration(seconds: 6));

      expect(engine.count('AccountRestoreRequest'), 0);
      expect(engine.count('AccountRestoreApprovers'), 0);
    });

    testWidgets('a denied request stops the share', (tester) async {
      final engine = _Engine()..requestStatus = 'denied';
      await pumpBrowser(tester, engine, workspaceId: 'ws-1');

      await tester.tap(find.byTooltip('More actions for photo.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.tap(find.byKey(RestoreKeys.back));
      await tester.pumpAndSettle();

      expect(engine.count('AccountRestoreUse'), 0);
    });
  });

  group('copy out of a workspace backup', () {
    testWidgets('a workspace backup asks for copy_out approval first', (
      tester,
    ) async {
      final engine = _Engine();
      final ffi = _Ffi(
        backupRows: [
          {'id': 'b-1', 'workspaceId': 'ws-1'},
        ],
      );
      final container = _container(engine, ffi: ffi);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _CopyHost(backupId: 'b-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('copy.open')));
      await tester.pumpAndSettle();
      expect(
        find.text('Ask an admin to approve copying these items out.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();

      final details = engine.input('AccountRestoreRequest')!['details'] as Map;
      expect(details['scope'], 'copy_out');
      expect(details['backupId'], 'b-1');
    });

    testWidgets('a personal backup never asks', (tester) async {
      final engine = _Engine();
      final ffi = _Ffi(
        backupRows: [
          {'id': 'b-1', 'workspaceId': ''},
        ],
      );
      final container = _container(engine, ffi: ffi);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _CopyHost(backupId: 'b-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('copy.open')));
      await tester.pumpAndSettle();

      expect(engine.count('AccountRestoreApprovers'), 0);
      expect(answers, [true]);
    });

    testWidgets('a denied request stops the copy', (tester) async {
      final engine = _Engine()..requestStatus = 'denied';
      final ffi = _Ffi(
        backupRows: [
          {'id': 'b-1', 'workspaceId': 'ws-1'},
        ],
      );
      final container = _container(engine, ffi: ffi);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _CopyHost(backupId: 'b-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('copy.open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.tap(find.byKey(RestoreKeys.back));
      await tester.pumpAndSettle();

      expect(engine.count('AccountRestoreUse'), 0);
      expect(answers, [false]);
    });
  });

  group('approval that expired before use', () {
    testWidgets('reads the expiry text', (tester) async {
      final engine = _Engine()
        ..requestStatus = 'approved'
        ..useExpired = true;
      final ffi = _Ffi(
        backupRows: [
          {'id': 'b-1', 'workspaceId': 'ws-1'},
        ],
      );
      final container = _container(engine, ffi: ffi);
      addTearDown(container.dispose);
      final answers = <bool>[];
      await _pump(
        tester,
        container,
        _CopyHost(backupId: 'b-1', answers: answers),
      );
      await tester.tap(find.byKey(const ValueKey('copy.open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RestoreKeys.ask));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.tap(find.byKey(RestoreKeys.start));
      await tester.pumpAndSettle();

      expect(
        find.text('This approval has expired. Ask for approval again.'),
        findsOneWidget,
      );
      expect(answers, isEmpty);
    });
  });

  group('change role sheet', () {
    testWidgets('Owner is drawn first and disabled', (tester) async {
      final engine = _Engine();
      final container = _container(engine);
      addTearDown(container.dispose);
      final roles = WorkspaceRoles.fromJson(_workspaceRoles);
      await _pump(tester, container, _RoleHost(roles: roles));
      await tester.tap(find.byKey(const ValueKey('role.open')));
      await tester.pumpAndSettle();

      final owner = tester.widget<ToneListRow>(
        find.byKey(const ValueKey('account.role.option.owner')),
      );
      expect(owner.onTap, isNull);
      await tester.tap(find.byKey(const ValueKey('account.role.option.owner')));
      await tester.pumpAndSettle();
      expect(engine.count('AccountWorkspaceSetMemberRole'), 0);
    });
  });
}
