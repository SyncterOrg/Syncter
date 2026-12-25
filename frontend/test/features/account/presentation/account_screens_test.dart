import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/application/account_pass_runner.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_space_store.dart';
import 'package:syncter/src/features/account/presentation/alerts_screen.dart';
import 'package:syncter/src/features/account/presentation/approval_watcher.dart';
import 'package:syncter/src/features/account/presentation/devices_screen.dart';
import 'package:syncter/src/features/account/presentation/forgot_password_screen.dart';
import 'package:syncter/src/features/account/presentation/recovery_key_screen.dart';
import 'package:syncter/src/features/account/presentation/recovery_key_settings_screen.dart';
import 'package:syncter/src/features/account/presentation/sign_out_sheet.dart';
import 'package:syncter/src/features/account/presentation/start_over_screen.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_biometrics.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_store.dart';
import 'package:syncter/src/features/app_lock/presentation/app_lock_screens.dart';

const _email = 'alex@example.test';
const _newPassword = 'new-password-for-test';
const _oldPassword = 'old-password-for-test';
const _resetCode = '246810';
const _mfaCode = '135790';
const _startOverCode = '11223344';
const _oldKey = 'OLDK-EYAB-CDEF-GHJK-MNPQ-RSTU-VWXY-2345';
const _newKey = 'NEWK-EYAB-CDEF-GHJK-MNPQ-RSTU-VWXY-2345';

/// One fake engine for the account and vault exports. It records each call
/// and returns what the real engine returns for these cases.
class _FakeEngine {
  _FakeEngine({
    this.bundleOpen = false,
    this.keysNotMoved = 0,
    this.mfa = false,
    this.approvalStates = const ['approved'],
  });

  bool bundleOpen;
  bool signedIn = true;
  final int keysNotMoved;
  final bool mfa;
  final List<String> approvalStates;

  /// The code with which the server refuses an answer to a request.
  String? approvalError;
  int _approvalIndex = 0;
  bool passDelayed = false;
  int signInFailures = 0;
  bool newKeyAfterSignIn = false;
  Completer<void>? passGate;

  /// Whether a sign-out reaches the server.
  bool serverReached = true;

  final List<(String, Map<String, dynamic>)> calls = [];

  List<String> exports() => [for (final c in calls) c.$1];

  Map<String, dynamic> _ok([Map<String, dynamic>? data]) => {
    'success': true,
    'data': data ?? <String, dynamic>{},
  };

  Map<String, dynamic> _fail(String code, [String? message]) => {
    'success': false,
    'error': message ?? 'engine refused',
    'code': code,
  };

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    switch (export) {
      case 'VaultStatus':
        return _ok({'exists': true, 'open': true, 'deviceKeyPresent': true});
      case 'AccountStatus':
        return _ok({
          'vaultOpen': true,
          'signedIn': signedIn,
          'emailVerified': true,
          'bundleOpen': bundleOpen,
          'waitingForDevices': false,
        });
      case 'AccountRequestPasswordReset':
        if (input['email'] != _email) return _fail('email_invalid');
        return _ok({'expiresIn': 600});
      case 'AccountResetPassword':
        if (input['code'] != _resetCode) return _fail('invalid_code');
        // The emailed code is the second step: it is sent by the reset itself.
        if (mfa && input['mfaMethod'] == 'email') return _ok({'success': true});
        if (mfa && input['mfaCode'] == null) return _fail('mfa_required');
        if (mfa && input['mfaCode'] != _mfaCode) {
          return _fail('invalid_code');
        }
        return _ok({'success': true});
      case 'AccountSignIn':
        if (signInFailures > 0) {
          signInFailures--;
          return _fail('network_error');
        }
        if (input['accountPassword'] != _newPassword) {
          return _fail('invalid_credentials');
        }
        signedIn = true;
        return _ok({
          'status': 'signed_in',
          'bundleOpen': bundleOpen,
          if (newKeyAfterSignIn) 'recoveryKey': _newKey,
        });
      case 'AccountPass':
        if (passDelayed) {
          passGate = Completer<void>();
          await passGate!.future;
        }
        return _ok({'skipped': false, 'handedOver': 0});
      case 'AccountStartOverCode':
        return _ok({'expiresIn': 600});
      case 'AccountStartOver':
        if (input['code'] != _startOverCode) return _fail('invalid_code');
        if (mfa && input['mfaCode'] == null) return _fail('mfa_required');
        bundleOpen = true;
        return _ok({'recoveryKey': _newKey, 'recoveryKeyUnconfirmed': true});
      case 'AccountRenewRecoveryKey':
        return _ok({'recoveryKey': _newKey});
      case 'AccountConfirmRecoveryKeySaved':
        return _ok({'recoveryKeyUnconfirmed': false});
      case 'AccountTryPreviousRecoveryKey':
        if (input['recoveryKey'] != _oldKey) {
          return _fail('recovery_key_invalid');
        }
        return _ok({'archiveId': 'a1', 'archivedAt': 1, 'backupCount': 2});
      case 'AccountListDevices':
        return _ok({
          'devices': [
            {
              'id': 'dev-this',
              'name': 'Mac',
              'platform': 'macos',
              'createdAt': '2026-12-19T10:00:00Z',
              'lastSeenAt': DateTime.now().toUtc().toIso8601String(),
              'city': 'Bengaluru',
              'current': true,
            },
            {
              'id': 'dev-pixel',
              'name': 'Pixel 9',
              'platform': 'android',
              'createdAt': '2026-12-19T10:00:00Z',
              'lastSeenAt': '2026-12-19T10:00:00Z',
              'city': '',
              'current': false,
            },
          ],
        });
      case 'AccountRenameDevice':
      case 'AccountSignOutDevice':
        return _ok({'success': true});
      case 'AccountSignOutCheck':
        return _ok({
          'signedIn': true,
          'backupsStopping': 2,
          'keysNotMoved': keysNotMoved,
        });
      case 'AccountSignOutThisDevice':
        if (keysNotMoved > 0) {
          return _fail(
            'keys_not_moved',
            'Some backups on this device are not in your account yet. Connect to the internet, then sign out.',
          );
        }
        signedIn = false;
        return _ok({'success': true, 'serverSignedOut': serverReached});
      case 'AccountAlertsList':
        return _ok({
          'alerts': [
            {
              'id': 'alert-1',
              'kind': 'keys_handed_over',
              'deviceName': 'Laptop',
              'city': 'Bengaluru',
              'refId': 'handover-1',
              'createdAt': '2026-12-19T10:00:00Z',
              'read': false,
            },
            {
              'id': 'alert-2',
              'kind': 'new_device_sign_in',
              'deviceName': 'Pixel 9',
              'city': '',
              'refId': '',
              'createdAt': '2026-12-19T10:00:00Z',
              'read': true,
            },
          ],
          'unreadCount': 1,
        });
      case 'AccountAlertsRead':
        return _ok({'success': true, 'marked': 1});
      case 'AccountHandoverNotMe':
        return _ok({'deviceId': 'dev-this'});
      case 'AccountSetPasswordAfterNotMe':
        return _ok({'success': true});
      case 'AccountApprovalList':
        return _ok({
          'approvals': [
            {
              'id': 'approval-1',
              'deviceName': 'Pixel 9',
              'platform': 'android',
              'city': 'Bengaluru',
              'requestedAt': '2026-12-19T10:00:00Z',
              'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
              'numbers': ['12', '47', '83'],
            },
          ],
        });
      case 'AccountApprovalRespond':
        if (approvalError != null) return _fail(approvalError!);
        final index = _approvalIndex < approvalStates.length
            ? _approvalIndex
            : approvalStates.length - 1;
        _approvalIndex++;
        return _ok({'status': approvalStates[index]});
    }
    return _fail('unexpected_export', 'unexpected $export');
  }
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  /// A write to this key fails, as in a locked keyring.
  String? refuses;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == refuses) throw StateError('key store');
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

class _MemoryLockStore implements AppLockStore {
  AppLockMode mode = AppLockMode.off;
  AppLockAutoLock autoLock = AppLockAutoLock.oneMinute;
  String? secret;

  /// The key store refuses every change.
  bool broken = false;

  void _check() {
    if (broken) throw StateError('key store');
  }

  @override
  Future<AppLockMode> readMode() async => mode;

  @override
  Future<void> writeMode(AppLockMode value) async {
    _check();
    mode = value;
  }

  @override
  Future<AppLockAutoLock> readAutoLock() async => autoLock;

  @override
  Future<void> writeAutoLock(AppLockAutoLock value) async {
    _check();
    autoLock = value;
  }

  @override
  Future<void> writeSecret(AppLockMode mode, String value) async {
    _check();
    secret = value;
    this.mode = mode;
  }

  @override
  Future<bool> matchesSecret(String value) async => value == secret;

  AppLockTries tries = const AppLockTries();

  @override
  Future<AppLockTries> readTries() async => tries;

  @override
  Future<void> writeTries(AppLockTries value) async => tries = value;

  @override
  Future<bool> wasOn() async => mode != AppLockMode.off;
}

class _FakeBiometrics implements AppLockBiometrics {
  const _FakeBiometrics();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> authenticate(String reason) async => false;
}

class _MemorySpaceStore implements WorkspaceSpaceStore {
  String value = '';

  @override
  Future<String> read() async => value;

  @override
  Future<void> write(String workspaceId) async => value = workspaceId;
}

ProviderContainer _container(
  _FakeEngine engine, {
  _MemoryLockStore? lockStore,
  AppLockBiometrics? biometrics,
}) {
  return ProviderContainer(
    overrides: [
      engineVaultProvider.overrideWith(
        (ref) => EngineVault(
          storage: _MemorySecureStorage(),
          deviceKey: true,
          call: engine.call,
        ),
      ),
      engineAccountProvider.overrideWith(
        (ref) => EngineAccount(
          serverUrl: () async => 'https://server.test',
          platform: 'macos',
          call: engine.call,
        ),
      ),
      appLockStoreProvider.overrideWith(
        (ref) => lockStore ?? _MemoryLockStore(),
      ),
      appLockBiometricsProvider.overrideWith(
        (ref) => biometrics ?? const _FakeBiometrics(),
      ),
      workspaceSpaceStoreProvider.overrideWithValue(_MemorySpaceStore()),
    ],
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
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

/// Buttons print their label in capitals, so match the label without case.
Future<void> _tapLabel(WidgetTester tester, String label) async {
  // The last match is the one on top: a sheet or a pushed page comes after
  // the screen behind it in the tree.
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ?? '').toUpperCase() == label.toUpperCase(),
  );
  await tester.ensureVisible(finder.last);
  await tester.tap(finder.last);
  await tester.pumpAndSettle();
}

Future<void> _enter(
  WidgetTester tester,
  ValueKey<String> key,
  String text,
) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.enterText(find.byKey(key), text);
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, ValueKey<Object> key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// Captures every debugPrint line for the log scan.
List<String> _captureLogs() {
  final lines = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) lines.add(message);
  };
  addTearDown(() => debugPrint = original);
  return lines;
}

void main() {
  group('forgot password', () {
    testWidgets('a wrong reset code shows the code error and keeps the form', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const ForgotPasswordScreen());

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, '000000');
      await _enter(tester, ForgotPasswordKeys.password, _newPassword);
      await _tapKey(tester, ForgotPasswordKeys.reset);

      expect(
        find.text('The code could not be verified. Check it and try again.'),
        findsOneWidget,
      );
      expect(engine.exports(), contains('AccountResetPassword'));
      expect(engine.exports(), isNot(contains('AccountSignIn')));
    });

    testWidgets('a short new password is refused before the engine', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const ForgotPasswordScreen());

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _resetCode);
      await _enter(tester, ForgotPasswordKeys.password, 'short');
      await _tapKey(tester, ForgotPasswordKeys.reset);

      expect(
        find.text('Use at least 12 characters for your password.'),
        findsOneWidget,
      );
      expect(engine.exports(), isNot(contains('AccountResetPassword')));
    });

    testWidgets('reset then sign-in with the keys here leaves the flow', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpen: true);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(
        tester,
        container,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ForgotPasswordScreen(),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _resetCode);
      await _enter(tester, ForgotPasswordKeys.password, _newPassword);
      await _tapKey(tester, ForgotPasswordKeys.reset);
      await tester.pumpAndSettle();

      expect(
        engine.exports(),
        containsAllInOrder(['AccountResetPassword', 'AccountSignIn']),
      );
      expect(find.byType(ForgotPasswordScreen), findsNothing);
    });

    testWidgets('a reset that makes the first keys shows the recovery key', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpen: true)..newKeyAfterSignIn = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const ForgotPasswordScreen());

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _resetCode);
      await _enter(tester, ForgotPasswordKeys.password, _newPassword);
      await _tapKey(tester, ForgotPasswordKeys.reset);
      await tester.pumpAndSettle();
      expect(find.text(formatRecoveryKey(_newKey)), findsOneWidget);

      await _tapKey(tester, const ValueKey<String>('recovery-key-saved'));
      await _tapKey(tester, const ValueKey<String>('recovery-key-continue'));
      expect(engine.exports(), contains('AccountConfirmRecoveryKeySaved'));
      expect(find.text(formatRecoveryKey(_newKey)), findsNothing);
    });

    testWidgets('a sign-in that fails after the reset only signs in again', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpen: true)..signInFailures = 1;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const ForgotPasswordScreen());

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _resetCode);
      await _enter(tester, ForgotPasswordKeys.password, _newPassword);
      await _tapKey(tester, ForgotPasswordKeys.reset);
      expect(find.textContaining('Your new password is set.'), findsOneWidget);

      await _tapKey(tester, ForgotPasswordKeys.reset);
      final exports = engine.exports();
      expect(exports.where((e) => e == 'AccountResetPassword'), hasLength(1));
      expect(exports.where((e) => e == 'AccountSignIn'), hasLength(2));
    });

    testWidgets('the second factor is asked when the reset needs it', (
      tester,
    ) async {
      final engine = _FakeEngine(mfa: true);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const ForgotPasswordScreen());

      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _resetCode);
      await _enter(tester, ForgotPasswordKeys.password, _newPassword);
      await _tapKey(tester, ForgotPasswordKeys.reset);

      expect(find.byKey(ForgotPasswordKeys.mfaCode), findsOneWidget);
      await _enter(tester, ForgotPasswordKeys.mfaCode, '000000');
      await _tapKey(tester, ForgotPasswordKeys.verify);
      expect(
        find.text("The code could not be verified. Check it and try again."),
        findsOneWidget,
      );
    });
  });

  testWidgets('Use email code sends the reset again with no code field', (
    tester,
  ) async {
    final engine = _FakeEngine(mfa: true);
    final container = _container(engine);
    addTearDown(container.dispose);
    await _pumpScreen(tester, container, const ForgotPasswordScreen());

    await _enter(tester, ForgotPasswordKeys.email, _email);
    await _enter(tester, ForgotPasswordKeys.code, _resetCode);
    await _enter(tester, ForgotPasswordKeys.password, _newPassword);
    await _tapKey(tester, ForgotPasswordKeys.reset);
    expect(find.byKey(ForgotPasswordKeys.mfaCode), findsOneWidget);

    await tester.ensureVisible(find.text('Use email code instead'));
    await tester.tap(find.text('Use email code instead'));
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final resets = [
      for (final call in engine.calls)
        if (call.$1 == 'AccountResetPassword') call.$2,
    ];
    expect(resets, hasLength(2));
    expect(resets.last['mfaMethod'], 'email');
    expect(resets.last.containsKey('mfaCode'), isFalse);
    expect(tester.takeException(), isNull);
  });

  group('start over', () {
    testWidgets('a wrong code shows the error; the right code shows the key', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const StartOverScreen());

      await _tapLabel(tester, 'Start over');
      expect(engine.exports(), contains('AccountStartOverCode'));

      await _enter(tester, StartOverKeys.code, '00000000');
      await _tapKey(tester, StartOverKeys.confirm);
      expect(
        find.text('The code could not be verified. Check it and try again.'),
        findsOneWidget,
      );

      await _enter(tester, StartOverKeys.code, _startOverCode);
      await _tapKey(tester, StartOverKeys.confirm);
      expect(find.textContaining('NEWK'), findsOneWidget);
    });

    testWidgets('a backup code works as the second step', (tester) async {
      final engine = _FakeEngine(mfa: true);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const StartOverScreen());
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await _tapLabel(tester, 'Start over');
      await _enter(tester, StartOverKeys.code, _startOverCode);
      await _tapKey(tester, StartOverKeys.confirm);
      await _tapKey(tester, StartOverKeys.useBackupCode);
      await _enter(tester, StartOverKeys.mfaCode, 'abcd-efgh-2345');
      await _tapKey(tester, StartOverKeys.confirm);

      final sent = engine.calls.lastWhere((c) => c.$1 == 'AccountStartOver').$2;
      expect(sent['mfaMethod'], 'recovery_code');
      expect(sent['mfaCode'], 'abcd-efgh-2345');
      expect(find.textContaining('NEWK'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a signed-in device renews the recovery key of the account', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const RecoveryKeySettingsScreen());

      await _tapLabel(tester, 'Renew recovery key');
      expect(find.textContaining('NEWK'), findsOneWidget);
      await _tapKey(tester, const ValueKey<String>('recovery-key-saved'));
      await _tapKey(tester, const ValueKey<String>('recovery-key-continue'));

      expect(
        engine.exports(),
        containsAllInOrder([
          'AccountRenewRecoveryKey',
          'AccountConfirmRecoveryKeySaved',
        ]),
      );
      expect(engine.exports(), isNot(contains('VaultRenewRecoveryKey')));
    });

    testWidgets('an old recovery key reports how many backups it opens', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const RecoveryKeySettingsScreen());

      await _tapLabel(tester, 'Try an old recovery key');
      await _enter(tester, RecoveryKeySettingsKeys.oldKey, _oldKey);
      await _tapLabel(tester, 'Check key');
      await tester.pumpAndSettle();

      expect(find.text('This key opens 2 older backups.'), findsOneWidget);
    });
  });

  group('devices', () {
    testWidgets('lists devices and renames one', (tester) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const DevicesScreen());

      expect(find.text('Pixel 9'), findsOneWidget);
      await tester.tap(find.text('Pixel 9'));
      await tester.pumpAndSettle();
      await _enter(tester, DeviceKeys.renameName, '  Work phone  ');
      await _tapKey(tester, DeviceKeys.renameSave);
      await tester.pumpAndSettle();

      final rename = engine.calls.firstWhere(
        (c) => c.$1 == 'AccountRenameDevice',
      );
      expect(rename.$2['deviceId'], 'dev-pixel');
      expect(rename.$2['name'], 'Work phone');
    });

    testWidgets('signing out another device asks first, then signs it out', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const DevicesScreen());

      await _tapLabel(tester, 'Sign out');
      expect(find.text('Sign out Pixel 9?'), findsOneWidget);
      expect(engine.exports(), isNot(contains('AccountSignOutDevice')));

      await _tapLabel(tester, 'Sign out and wipe');
      await tester.pumpAndSettle();
      expect(engine.exports(), contains('AccountSignOutDevice'));
    });

    testWidgets('signing out this device shows the backups that stop', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const DevicesScreen());

      await _tapKey(tester, DeviceKeys.signOutThis);
      expect(find.text('2 backups'), findsOneWidget);
      await _tapKey(tester, SignOutKeys.confirm);
      await tester.pumpAndSettle();

      expect(engine.exports(), contains('AccountSignOutThisDevice'));
    });

    testWidgets('a sign-out that the server did not hear of says so', (
      tester,
    ) async {
      final engine = _FakeEngine()..serverReached = false;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(
        tester,
        container,
        KeyedSubtree(key: rootToastAnchorKey, child: const DevicesScreen()),
      );

      await _tapKey(tester, DeviceKeys.signOutThis);
      await tester.tap(find.byKey(SignOutKeys.confirm));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Signed out on this device only'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('a sign-out turns the app lock off, and says so before', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..secret = '123456';
      final container = _container(engine, lockStore: store);
      addTearDown(container.dispose);
      // As the gate of the app does.
      container.listen(appLockControllerProvider, (_, _) {});
      await container.read(appLockControllerProvider.notifier).ready;
      await _pumpScreen(tester, container, const DevicesScreen());

      await _tapKey(tester, DeviceKeys.signOutThis);
      expect(find.textContaining('The app lock turns off.'), findsOneWidget);
      expect(store.mode, AppLockMode.pin);
      await _tapKey(tester, SignOutKeys.confirm);
      await tester.pumpAndSettle();

      expect(store.mode, AppLockMode.off);
      expect(container.read(appLockControllerProvider).covered, isFalse);
    });

    testWidgets('a refused sign-out keeps the app lock', (tester) async {
      final engine = _FakeEngine(keysNotMoved: 3);
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..secret = '123456';
      final container = _container(engine, lockStore: store);
      addTearDown(container.dispose);
      // As the gate of the app does.
      container.listen(appLockControllerProvider, (_, _) {});
      await container.read(appLockControllerProvider.notifier).ready;
      await _pumpScreen(tester, container, const DevicesScreen());

      await _tapKey(tester, DeviceKeys.signOutThis);
      await _tapKey(tester, SignOutKeys.confirm);
      await tester.pumpAndSettle();

      expect(engine.signedIn, isTrue);
      expect(store.mode, AppLockMode.pin);
    });

    testWidgets('keys only on this device refuse the sign-out and keep it on', (
      tester,
    ) async {
      final engine = _FakeEngine(keysNotMoved: 3);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const DevicesScreen());

      await _tapKey(tester, DeviceKeys.signOutThis);
      await tester.pumpAndSettle();
      await _tapKey(tester, SignOutKeys.confirm);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Some backups on this device are not in your account yet. Connect to the internet, then sign out.',
        ),
        findsOneWidget,
      );
      expect(find.byType(DevicesScreen), findsOneWidget);
      expect(engine.signedIn, isTrue);
    });
  });

  group('alerts', () {
    test('the alerts of the server have titles and say what to do', () {
      for (final kind in [
        'earlier_devices_signed_out',
        'company_sign_in_changed',
      ]) {
        expect(alertTitle(kind), isNot('Security event'));
        final alert = AccountAlert.fromJson({'id': 'a', 'kind': kind});
        expect(alertDetail(alert), contains("If this wasn't you"));
      }
    });

    testWidgets('opening an alert marks it read', (tester) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const AlertsScreen());

      expect(find.text('Your password was reset'), findsOneWidget);
      await tester.tap(find.text('Your password was reset'));
      await tester.pumpAndSettle();

      final read = engine.calls.firstWhere((c) => c.$1 == 'AccountAlertsRead');
      expect(read.$2['ids'], ['alert-1']);
    });

    testWidgets('leaving without a new password asks first', (tester) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const AlertsScreen());
      await tester.tap(find.text('Your password was reset'));
      await tester.pumpAndSettle();
      await _tapKey(tester, AlertKeys.wasnt);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Leave without a new password?'), findsOneWidget);
      await _tapLabel(tester, 'Set a new password');
      expect(find.byKey(AlertKeys.newPassword), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tapLabel(tester, 'Leave');
      expect(find.byKey(AlertKeys.newPassword), findsNothing);
      expect(find.byType(AlertsScreen), findsOneWidget);

      // The page can be opened again while the server allows the change.
      await tester.tap(find.text('Your password was reset'));
      await tester.pumpAndSettle();
      await _tapKey(tester, AlertKeys.wasnt);
      expect(find.byKey(AlertKeys.newPassword), findsOneWidget);
    });

    testWidgets('"This wasn\'t me" then a new password after the grant', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(tester, container, const AlertsScreen());

      await tester.tap(find.text('Your password was reset'));
      await tester.pumpAndSettle();
      await _tapKey(tester, AlertKeys.wasnt);
      await tester.pumpAndSettle();

      expect(engine.exports(), contains('AccountHandoverNotMe'));
      final handover = engine.calls.firstWhere(
        (c) => c.$1 == 'AccountHandoverNotMe',
      );
      expect(handover.$2['handoverId'], 'handover-1');

      await _enter(tester, AlertKeys.newPassword, _newPassword);
      await _enter(tester, AlertKeys.confirmPassword, _newPassword);
      await _tapKey(tester, AlertKeys.confirm);
      await tester.pumpAndSettle();
      expect(engine.exports(), contains('AccountSetPasswordAfterNotMe'));
    });
  });

  group('approving a device', () {
    testWidgets('picking the number on the new device approves it', (
      tester,
    ) async {
      final engine = _FakeEngine(
        bundleOpen: true,
        approvalStates: const ['approved'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(
        tester,
        container,
        const AccountApprovalWatcher(
          pollEvery: Duration(hours: 1),
          child: Scaffold(body: Text('app')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New sign-in'), findsOneWidget);
      await _tapKey(tester, ApprovalKeys.number('47'));
      await tester.pumpAndSettle();

      final respond = engine.calls.firstWhere(
        (c) => c.$1 == 'AccountApprovalRespond',
      );
      expect(respond.$2['number'], '47');
      expect(find.text('New sign-in'), findsNothing);
    });

    testWidgets('"That\'s not me" refuses the request', (tester) async {
      final engine = _FakeEngine(
        bundleOpen: true,
        approvalStates: const ['denied'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(
        tester,
        container,
        const AccountApprovalWatcher(
          pollEvery: Duration(hours: 1),
          child: Scaffold(body: Text('app')),
        ),
      );
      await tester.pumpAndSettle();

      await _tapKey(tester, ApprovalKeys.notMe);
      await tester.pumpAndSettle();

      final respond = engine.calls.firstWhere(
        (c) => c.$1 == 'AccountApprovalRespond',
      );
      expect(respond.$2['notMe'], isTrue);
      expect(respond.$2.containsKey('number'), isFalse);
    });

    for (final (code, text) in [
      ('approval_not_found', 'This request is no longer open.'),
      ('approval_resolved', 'This request was already answered.'),
      ('approval_expired', 'This request expired.'),
    ]) {
      testWidgets('a request that is over closes the sheet ($code)', (
        tester,
      ) async {
        final engine = _FakeEngine(bundleOpen: true)..approvalError = code;
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pumpScreen(
          tester,
          container,
          AccountApprovalWatcher(
            pollEvery: const Duration(hours: 1),
            child: Scaffold(key: rootToastAnchorKey, body: const Text('app')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ApprovalKeys.number('47')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(find.text('New sign-in'), findsNothing);
        expect(find.text(text), findsOneWidget);
        await tester.pumpAndSettle();
      });
    }

    testWidgets('an answer that did not arrive leaves the sheet, with Close', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpen: true)
        ..approvalError = 'network_error';
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpScreen(
        tester,
        container,
        const AccountApprovalWatcher(
          pollEvery: Duration(hours: 1),
          child: Scaffold(body: Text('app')),
        ),
      );
      await tester.pumpAndSettle();
      await _tapKey(tester, ApprovalKeys.notMe);
      expect(find.text('New sign-in'), findsOneWidget);

      await _tapLabel(tester, 'Close');
      expect(find.text('New sign-in'), findsNothing);
    });
  });

  group('account pass', () {
    test('a second pass while one runs does nothing', () async {
      final engine = _FakeEngine()..passDelayed = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      final runner = container.read(accountPassRunnerProvider);

      final first = runner.run();
      final second = await runner.run();
      expect(second, isFalse);
      expect(runner.running, isTrue);

      engine.passGate!.complete();
      expect(await first, isTrue);
      expect(runner.running, isFalse);
      expect(engine.exports().where((e) => e == 'AccountPass'), hasLength(1));

      engine.passDelayed = false;
      expect(await runner.run(), isTrue);
      expect(engine.exports().where((e) => e == 'AccountPass'), hasLength(2));
    });

    test('a failed pass is logged and the next one still runs', () async {
      final logs = _captureLogs();
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      final runner = container.read(accountPassRunnerProvider);

      final failing = AccountPassRunner(
        EngineAccount(
          serverUrl: () async => '',
          platform: 'macos',
          call: (export, input) async => {
            'success': false,
            'error': 'down',
            'code': 'network_error',
          },
        ),
      );
      expect(await failing.run(), isTrue);
      expect(failing.running, isFalse);
      expect(logs.any((l) => l.contains('AccountPassRunner')), isTrue);
      expect(await runner.run(), isTrue);
    });
  });

  group('app lock', () {
    test('starts locked when a lock is set; off stays unlocked', () async {
      final store = _MemoryLockStore()..mode = AppLockMode.pin;
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      final controller = container.read(appLockControllerProvider.notifier);
      await controller.ready;
      expect(container.read(appLockControllerProvider).locked, isTrue);

      final off = _MemoryLockStore();
      final offContainer = _container(_FakeEngine(), lockStore: off);
      addTearDown(offContainer.dispose);
      final offController = offContainer.read(
        appLockControllerProvider.notifier,
      );
      await offController.ready;
      expect(offContainer.read(appLockControllerProvider).locked, isFalse);
    });

    test('locks again after the idle time, not before', () async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..autoLock = AppLockAutoLock.fiveMinutes;
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      final controller = container.read(appLockControllerProvider.notifier);
      await controller.ready;
      store.secret = '123456';
      expect(await controller.unlockWithSecret('123456'), isTrue);
      expect(container.read(appLockControllerProvider).locked, isFalse);

      final start = DateTime(2026, 12, 21, 9);
      controller.onPaused(start);
      controller.onResumed(start.add(const Duration(minutes: 4)));
      expect(container.read(appLockControllerProvider).locked, isFalse);

      controller.onPaused(start);
      controller.onResumed(start.add(const Duration(minutes: 5)));
      expect(container.read(appLockControllerProvider).locked, isTrue);
    });

    test('a wrong PIN stays locked; the right PIN opens', () async {
      final store = _MemoryLockStore()..mode = AppLockMode.pin;
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      final controller = container.read(appLockControllerProvider.notifier);
      await controller.ready;
      await controller.turnOn(AppLockMode.pin, secret: '424242');

      expect(await controller.unlockWithSecret('000000'), isFalse);
      expect(container.read(appLockControllerProvider).locked, isTrue);
      expect(await controller.unlockWithSecret('424242'), isTrue);
      expect(container.read(appLockControllerProvider).locked, isFalse);
    });

    test('turning the lock off stores Off and opens the screens', () async {
      final store = _MemoryLockStore()..mode = AppLockMode.pin;
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      final controller = container.read(appLockControllerProvider.notifier);
      await controller.ready;

      await controller.turnOff();
      expect(store.mode, AppLockMode.off);
      expect(container.read(appLockControllerProvider).locked, isFalse);
    });

    testWidgets('the lock screen covers the app until the PIN opens it', (
      tester,
    ) async {
      final store = _MemoryLockStore()
        ..mode = AppLockMode.pin
        ..secret = '424242';
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      await container.read(appLockControllerProvider.notifier).ready;
      final gate = AppLockGate(
        child: const Scaffold(body: Text('app content')),
      );
      await _pumpScreen(tester, container, gate);

      expect(find.text('Syncter is locked'), findsOneWidget);
      await _enter(tester, AppLockKeys.secret, '000000');
      await _tapLabel(tester, 'Unlock');
      expect(find.text("That PIN isn't right. Try again."), findsOneWidget);

      await _enter(tester, AppLockKeys.secret, '424242');
      await _tapLabel(tester, 'Unlock');
      await tester.pumpAndSettle();
      expect(find.text('Syncter is locked'), findsNothing);
    });

    testWidgets('settings turn on a PIN once both entries match', (
      tester,
    ) async {
      final store = _MemoryLockStore();
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      await container.read(appLockControllerProvider.notifier).ready;
      await _pumpScreen(tester, container, const AppLockSettingsScreen());

      await _tapKey(tester, AppLockKeys.pinOption);
      await tester.pumpAndSettle();
      await _enter(tester, AppLockKeys.pin, '123456');
      await _tapLabel(tester, 'Continue');
      await _enter(tester, AppLockKeys.pin, '123456');
      await _tapLabel(tester, 'Save PIN');
      await tester.pumpAndSettle();

      expect(store.mode, AppLockMode.pin);
      expect(store.secret, '123456');
    });

    testWidgets('mismatched PIN entries ask again and save nothing', (
      tester,
    ) async {
      final store = _MemoryLockStore();
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      await container.read(appLockControllerProvider.notifier).ready;
      await _pumpScreen(tester, container, const AppLockSettingsScreen());

      await _tapKey(tester, AppLockKeys.pinOption);
      await tester.pumpAndSettle();
      await _enter(tester, AppLockKeys.pin, '123456');
      await _tapLabel(tester, 'Continue');
      await _enter(tester, AppLockKeys.pin, '654321');
      await _tapLabel(tester, 'Save PIN');
      await tester.pumpAndSettle();

      expect(find.text("The PINs don't match. Start again."), findsOneWidget);
      expect(store.mode, AppLockMode.off);
      expect(store.secret, isNull);
    });

    testWidgets('a PIN that the key store refuses says so and can be saved', (
      tester,
    ) async {
      final store = _MemoryLockStore()..broken = true;
      final container = _container(_FakeEngine(), lockStore: store);
      addTearDown(container.dispose);
      await container.read(appLockControllerProvider.notifier).ready;
      await _pumpScreen(tester, container, const AppLockSettingsScreen());

      await _tapKey(tester, AppLockKeys.pinOption);
      await _enter(tester, AppLockKeys.pin, '123456');
      await _tapLabel(tester, 'Continue');
      await _enter(tester, AppLockKeys.pin, '123456');
      await _tapLabel(tester, 'Save PIN');
      expect(
        find.text("Couldn't save the app lock. Try again."),
        findsOneWidget,
      );
      expect(container.read(appLockControllerProvider).mode, AppLockMode.off);

      store.broken = false;
      await _tapLabel(tester, 'Save PIN');
      expect(store.mode, AppLockMode.pin);
      expect(tester.takeException(), isNull);
    });

    test('a change that stops half way keeps the lock from before', () async {
      final storage = _MemorySecureStorage();
      final store = SecureAppLockStore(storage: storage, iterations: 1000);
      await store.writeSecret(AppLockMode.pin, '424242');
      storage.refuses = 'syncter.app-lock.mode';

      await expectLater(
        store.writeSecret(AppLockMode.password, 'a new password'),
        throwsStateError,
      );
      expect(await store.readMode(), AppLockMode.pin);
      expect(await store.matchesSecret('424242'), isTrue);
      expect(await store.matchesSecret('a new password'), isFalse);
    });

    test('the store keeps only a salted hash of the PIN', () async {
      final storage = _MemorySecureStorage();
      final store = SecureAppLockStore(storage: storage, iterations: 1000);
      await store.writeSecret(AppLockMode.pin, '424242');

      expect(await store.matchesSecret('424242'), isTrue);
      expect(await store.matchesSecret('000000'), isFalse);
      expect(storage.values.values.any((v) => v.contains('424242')), isFalse);
    });
  });

  test('no password, code or key reaches a log line', () async {
    final logs = _captureLogs();
    final engine = _FakeEngine();
    final container = _container(engine);
    addTearDown(container.dispose);

    try {
      await container
          .read(engineAccountProvider)
          .requestPasswordReset('nobody@example.test');
    } on Object {
      // The fake refuses the address; the scan below covers what was logged.
    }
    try {
      await container
          .read(engineAccountProvider)
          .resetPassword(email: _email, code: '000000', password: _newPassword);
    } on Object {
      // The fake refuses the code; the scan below covers what was logged.
    }
    try {
      await container.read(engineAccountProvider).startOver(code: '1234');
    } on Object {
      // Refused, as above.
    }

    for (final line in logs) {
      expect(line.contains(_newPassword), isFalse);
      expect(line.contains(_oldPassword), isFalse);
      expect(line.contains('000000'), isFalse);
      expect(line.contains(_newKey), isFalse);
    }
  });
}
