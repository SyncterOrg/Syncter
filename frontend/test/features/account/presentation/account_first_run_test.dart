import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/application/account_pass_runner.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/account_flow.dart';
import 'package:syncter/src/features/account/presentation/add_device_screen.dart';
import 'package:syncter/src/features/account/presentation/first_run_screen.dart';
import 'package:syncter/src/features/account/presentation/forgot_password_screen.dart';
import 'package:syncter/src/features/account/presentation/gate_ui.dart';
import 'package:syncter/src/features/account/presentation/recovery_key_screen.dart';
import 'package:syncter/src/features/account/presentation/second_step_screen.dart';
import 'package:syncter/src/features/account/presentation/sign_in_screen.dart';
import 'package:syncter/src/features/account/presentation/sign_up_screen.dart';
import 'package:syncter/src/features/account/presentation/vault_gate.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

const _password = 'right-password-for-test';
const _badPassword = 'wrong-password-for-test';
const _mfaCode = '654321';
const _emailCode = '123456';
const _accountKey = 'ABCD-EFGH-JKMN-PQRS-TUVW-XYZ2-3456-7889';
const _email = 'alex@example.test';

/// One fake engine for the vault and account exports. It records every call
/// and returns what the real engine returns for these cases.
class _FakeEngine {
  _FakeEngine({
    this.vaultExists = false,
    this.mfa = false,
    this.bundleOpenAfterSignIn = true,
    this.backupsMoved = 0,
    this.newKeyAfterSignIn = false,
    this.approvalStates = const ['pending'],
    this.tapStates = const ['waiting'],
  });

  /// Sign-in tap statuses returned in order; the last one repeats.
  final List<String> tapStates;
  int _tapPolls = 0;

  final bool mfa;
  final bool bundleOpenAfterSignIn;
  final int backupsMoved;

  /// The account had no keys yet, so the sign-in makes them.
  final bool newKeyAfterSignIn;

  /// Approval statuses returned in order; the last one repeats.
  final List<String> approvalStates;

  /// How many requests to another device fail before one works.
  int approvalFailures = 0;

  /// The engine works on one account call at a time: while a sign-in waits
  /// here, `AccountStatus` waits too.
  Completer<void>? signInGate;

  /// This device's own backups are not in the account yet, so the engine
  /// refuses to remove their keys.
  bool keysNotMoved = false;

  bool vaultExists;
  bool vaultOpen = false;
  bool signedIn = false;
  bool bundleOpen = false;
  bool emailVerified = true;
  int _approvalPolls = 0;
  final List<(String, Map<String, dynamic>)> calls = [];

  bool called(String export) => calls.any((c) => c.$1 == export);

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
    if (export == 'AccountSignIn' || export == 'AccountStatus') {
      await signInGate?.future;
    }
    switch (export) {
      case 'VaultStatus':
        return _ok({
          'exists': vaultExists,
          'open': vaultOpen,
          'deviceKeyPresent': vaultExists,
        });
      case 'VaultCreateLocal':
        vaultExists = true;
        vaultOpen = true;
        return _ok({'recoveryKey': 'WVXY-ABCD-EFGH-JKMN-PQRS-TUVW-2345-6789'});
      case 'VaultRenewRecoveryKey':
        if (signedIn) return _fail('ACCOUNT_RECOVERY_KEY');
        return _ok({'recoveryKey': 'WVXY-ABCD-EFGH-JKMN-PQRS-TUVW-2345-6789'});
      case 'VaultOpenWithDeviceKey':
        if (!vaultExists) return _fail('DEVICE_KEY_MISSING');
        vaultOpen = true;
        return _ok();
      case 'VaultConfirmRecoveryKeySaved':
        return _ok({'recoveryKeyUnconfirmed': false});
      case 'AccountStatus':
        return _ok({
          'vaultOpen': vaultOpen,
          'hasPassword': true,
          'signedIn': signedIn,
          'emailVerified': emailVerified,
          'bundleOpen': bundleOpen,
        });
      case 'AccountSignUp':
        if (!vaultOpen) return _fail('vault_not_open');
        if ((input['accountPassword'] as String).trim().length < 12) {
          return _fail('password_too_short');
        }
        signedIn = true;
        emailVerified = false;
        return _ok({'emailCodeSent': true, 'email': _email});
      case 'AccountConfirmEmail':
        if (input['code'] != _emailCode) return _fail('invalid_code');
        bundleOpen = true;
        emailVerified = true;
        return _ok({
          'emailVerified': true,
          'setupDone': true,
          'recoveryKey': _accountKey,
        });
      case 'AccountResetPassword':
        return _ok({'success': true});
      case 'AccountResendCode':
        return _ok({'emailCodeSent': true, 'expiresIn': 600});
      case 'AccountSignIn':
        if (input['accountPassword'] != _password) {
          return _fail('invalid_credentials');
        }
        if (mfa) {
          return _ok({
            'status': 'mfa_required',
            'methods': ['totp', 'email', 'device'],
            'expiresIn': 300,
          });
        }
        return _signedInStep();
      case 'AccountSignInRequestTap':
        _tapPolls = 0;
        return _ok({'number': '52', 'expiresIn': 120});
      case 'AccountSignInTapStatus':
        final index = _tapPolls < tapStates.length
            ? _tapPolls
            : tapStates.length - 1;
        _tapPolls++;
        return _ok({'status': tapStates[index]});
      case 'AccountSignInMFA':
        if (input['method'] == 'device') {
          if (tapStates.last != 'approved') return _fail('mfa_required');
          return _signedInStep();
        }
        if (input['code'] != _mfaCode) return _fail('invalid_code');
        return _signedInStep();
      case 'AccountRequestApproval':
        if (approvalFailures > 0) {
          approvalFailures--;
          return _fail('NETWORK', 'Your devices could not be reached.');
        }
        _approvalPolls = 0;
        return _ok({
          'approvalId': 'approval-1',
          'number': '47',
          'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
        });
      case 'AccountApprovalStatus':
        final index = _approvalPolls < approvalStates.length
            ? _approvalPolls
            : approvalStates.length - 1;
        _approvalPolls++;
        final status = approvalStates[index];
        if (status == 'approved') bundleOpen = true;
        return _ok({'status': status, 'bundleOpen': bundleOpen});
      case 'AccountUnlockWithRecoveryKey':
        if (input['recoveryKey'] != _accountKey) {
          return _fail('recovery_key_wrong');
        }
        bundleOpen = true;
        return _ok({'bundleOpen': true});
      case 'AccountUnlockWithPassword':
        if (input['accountPassword'] != _password) {
          return _fail('password_wrong');
        }
        bundleOpen = true;
        return _ok({'bundleOpen': true});
      case 'AccountConfirmRecoveryKeySaved':
        return _ok({'recoveryKeyUnconfirmed': false});
      case 'AccountSignOutThisDevice':
        if (keysNotMoved) return _fail('keys_not_moved');
        signedIn = false;
        return _ok({'success': true, 'serverSignedOut': true});
    }
    return _fail('UNKNOWN_EXPORT');
  }

  Map<String, dynamic> _signedInStep() {
    signedIn = true;
    bundleOpen = bundleOpenAfterSignIn;
    return _ok({
      'status': 'signed_in',
      'bundleOpen': bundleOpenAfterSignIn,
      if (backupsMoved > 0) 'backupsMoved': backupsMoved,
      if (newKeyAfterSignIn) 'recoveryKey': _accountKey,
    });
  }
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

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
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

ProviderContainer _container(_FakeEngine engine) {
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
    ],
  );
}

Future<void> _pumpApp(WidgetTester tester, ProviderContainer container) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const VaultGate(child: Text('app content')),
      ),
    ),
  );
  await container.read(vaultGateControllerProvider.notifier).start();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Buttons print their label in capitals, so match the label without case.
Future<void> _tapLabel(WidgetTester tester, String label) async {
  final button = find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ?? '').toUpperCase() == label.toUpperCase(),
  );
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _tapKey(WidgetTester tester, ValueKey<String> key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _enter(
  WidgetTester tester,
  ValueKey<String> key,
  String text,
) async {
  await tester.enterText(
    find.descendant(of: find.byKey(key), matching: find.byType(EditableText)),
    text,
  );
  await tester.pump();
}

void main() {
  group('first run choice', () {
    testWidgets('shows Sign in, Create account and the no-account link', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);

      await _pumpApp(tester, container);

      expect(find.text('Welcome to Syncter'), findsOneWidget);
      expect(find.text('Use without an account'), findsOneWidget);
      expect(find.text('SIGN IN'), findsOneWidget);
      expect(find.text('CREATE ACCOUNT'), findsOneWidget);
      expect(engine.called('VaultCreateLocal'), isFalse);
    });

    testWidgets('web variant shows only Sign in and Create account', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncServerUrlProvider.overrideWith(
              (ref) async => SyncClientService.defaultServerAddress,
            ),
          ],
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: const FirstRunScreen(allowNoAccount: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Use without an account'), findsNothing);
      expect(find.text('SIGN IN'), findsOneWidget);
      expect(find.text('CREATE ACCOUNT'), findsOneWidget);
    });

    testWidgets('a device that already has a vault never sees the choice', (
      tester,
    ) async {
      final engine = _FakeEngine(vaultExists: true);
      final container = _container(engine);
      addTearDown(container.dispose);

      await _pumpApp(tester, container);

      expect(find.text('Welcome to Syncter'), findsNothing);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('no-account link goes to the recovery key screen', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);

      await _tapLabel(tester, 'Use without an account');

      expect(engine.called('VaultCreateLocal'), isTrue);
      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(find.byType(RecoveryKeyScreen), findsOneWidget);
    });
  });

  group('sign in', () {
    testWidgets('wrong password shows the sign-in error', (tester) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _badPassword);
      await _tapKey(tester, SignInKeys.continueButton);

      expect(
        find.text(
          'You could not be signed in. Check your details and try again.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(SignInKeys.createAgain), findsNothing);
      expect(find.text('app content'), findsNothing);
    });

    testWidgets('signs in with the two-step code and opens the app', (
      tester,
    ) async {
      final engine = _FakeEngine(mfa: true);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      expect(find.text('Two-step verification'), findsOneWidget);
      expect(find.text('Use email code instead'), findsOneWidget);

      await _enter(tester, SecondStepKeys.code, _mfaCode);
      await _tapKey(tester, SecondStepKeys.verify);

      expect(engine.called('AccountSignInMFA'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('approve on another device signs in once it is approved', (
      tester,
    ) async {
      final engine = _FakeEngine(
        mfa: true,
        tapStates: const ['waiting', 'approved'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);
      await _tapLabel(tester, 'Approve on another device');

      expect(find.text('52'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));

      expect(engine.called('AccountSignInMFA'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('a denied tap says so and goes back to the codes', (
      tester,
    ) async {
      final engine = _FakeEngine(mfa: true, tapStates: const ['denied']);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);
      await _tapLabel(tester, 'Approve on another device');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Your other device said this sign-in is not you.'),
        findsOneWidget,
      );
      expect(engine.called('AccountSignInMFA'), isFalse);
      expect(find.byKey(SecondStepKeys.verify), findsOneWidget);
    });

    testWidgets('a device without keys goes to add a device and then opens', (
      tester,
    ) async {
      final engine = _FakeEngine(
        bundleOpenAfterSignIn: false,
        approvalStates: const ['pending', 'approved'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      expect(find.byType(AddDeviceScreen), findsOneWidget);
      expect(find.text('47'), findsOneWidget);
      expect(find.textContaining('Waiting... '), findsOneWidget);
      expect(find.textContaining(' left'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));

      expect(engine.called('AccountApprovalStatus'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('backups moved message shows once before the app opens', (
      tester,
    ) async {
      final engine = _FakeEngine(backupsMoved: 2);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');

      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      expect(find.text('Moved 2 backups into your account.'), findsOneWidget);
      expect(find.text('app content'), findsNothing);

      await tester.tap(find.byKey(SignInKeys.movedContinue));
      await tester.pumpAndSettle();

      expect(find.text('app content'), findsOneWidget);
      expect(find.text('Moved 2 backups into your account.'), findsNothing);
    });
  });

  group('a sign-in that the person leaves', () {
    testWidgets('opens the app once the engine is done with it', (
      tester,
    ) async {
      final engine = _FakeEngine()..signInGate = Completer<void>();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);
      expect(engine.called('AccountSignIn'), isTrue);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SignInScreen), findsNothing);
      expect(find.text('Welcome to Syncter'), findsOneWidget);

      engine.signInGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('app content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stays on the first page when it is refused', (tester) async {
      final engine = _FakeEngine()..signInGate = Completer<void>();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _badPassword);
      await _tapKey(tester, SignInKeys.continueButton);

      await tester.binding.handlePopRoute();
      await tester.pump();
      engine.signInGate!.complete();
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Syncter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after a new password, while the keys are on their way', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpenAfterSignIn: false);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _tapLabel(tester, 'Forgot password?');
      await tester.pumpAndSettle();
      await _enter(tester, ForgotPasswordKeys.email, _email);
      await _enter(tester, ForgotPasswordKeys.code, _emailCode);
      await _enter(tester, ForgotPasswordKeys.password, _password);
      await _tapKey(tester, ForgotPasswordKeys.reset);
      expect(engine.signedIn, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(find.byType(SignInScreen), findsNothing);
      expect(find.text('app content'), findsOneWidget);
      expect(container.read(accountKeysMissingProvider), isTrue);
    });
  });

  testWidgets(
    'sign-in and create account open the keyboard on a computer only',
    (tester) async {
      final container = _container(_FakeEngine());
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      final onComputer = defaultTargetPlatform == TargetPlatform.macOS;
      for (final screen in const [
        SignInScreen(),
        SignInScreen(email: _email),
        SignUpScreen(),
      ]) {
        final navigator = tester.state<NavigatorState>(find.byType(Navigator))
          ..push<void>(accountFlowRoute((_) => screen));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, onComputer, reason: '$screen');
        navigator.pop();
        await tester.pumpAndSettle();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('a sign-in goes back to the page that opened it', (tester) async {
    final engine = _FakeEngine(vaultExists: true);
    final container = _container(engine);
    addTearDown(container.dispose);
    await _pumpApp(tester, container);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator))
      ..push<void>(
        MaterialPageRoute<void>(builder: (_) => const Text('invite page')),
      )
      ..push<void>(accountFlowRoute((_) => const SignInScreen()));
    await tester.pumpAndSettle();

    await _enter(tester, SignInKeys.email, _email);
    await _enter(tester, SignInKeys.password, _password);
    await _tapKey(tester, SignInKeys.continueButton);
    await tester.pumpAndSettle();

    expect(find.byType(SignInScreen), findsNothing);
    expect(find.text('invite page'), findsOneWidget);
    expect(navigator.canPop(), isTrue);
  });

  testWidgets('an account the server lost can be created again', (
    tester,
  ) async {
    final engine = _FakeEngine(vaultExists: true);
    final container = _container(engine);
    addTearDown(container.dispose);
    await _pumpApp(tester, container);
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push<void>(
            accountFlowRoute(
              (_) => const SignInScreen(email: _email, sessionEnded: true),
            ),
          ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(SignInKeys.createAgain), findsNothing);

    await _enter(tester, SignInKeys.password, _badPassword);
    await _tapKey(tester, SignInKeys.continueButton);
    await _tapKey(tester, SignInKeys.createAgain);
    await tester.pumpAndSettle();
    await _enter(tester, SignUpKeys.password, _password);
    await _tapKey(tester, SignUpKeys.create);
    final signUp = engine.calls.lastWhere((c) => c.$1 == 'AccountSignUp').$2;
    expect(signUp['email'], _email);

    await _enter(tester, SignUpKeys.code, _emailCode);
    await _tapKey(tester, SignUpKeys.verify);
    await _tapKey(tester, const ValueKey('recovery-key-saved'));
    await _tapKey(tester, const ValueKey('recovery-key-continue'));
    await tester.pumpAndSettle();
    expect(find.byType(SignUpScreen), findsNothing);
    expect(find.byType(SignInScreen), findsNothing);
    expect(find.text('app content'), findsOneWidget);
  });

  group('a sign-in that makes the first keys', () {
    for (final mfa in [false, true]) {
      testWidgets(
        'shows the recovery key before the app opens${mfa ? ' (two-step)' : ''}',
        (tester) async {
          final engine = _FakeEngine(
            mfa: mfa,
            newKeyAfterSignIn: true,
            backupsMoved: 1,
          );
          final container = _container(engine);
          addTearDown(container.dispose);
          await _pumpApp(tester, container);
          await _tapLabel(tester, 'Sign in');
          await _enter(tester, SignInKeys.email, _email);
          await _enter(tester, SignInKeys.password, _password);
          await _tapKey(tester, SignInKeys.continueButton);
          if (mfa) {
            await _enter(tester, SecondStepKeys.code, _mfaCode);
            await _tapKey(tester, SecondStepKeys.verify);
          }
          await tester.pumpAndSettle();

          expect(find.text(formatRecoveryKey(_accountKey)), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text(formatRecoveryKey(_accountKey)), findsOneWidget);

          await _tapKey(tester, const ValueKey('recovery-key-saved'));
          await _tapKey(tester, const ValueKey('recovery-key-continue'));
          await tester.pumpAndSettle();
          expect(engine.called('AccountConfirmRecoveryKeySaved'), isTrue);
          expect(
            find.text('Moved 1 backup into your account.'),
            findsOneWidget,
          );

          await _tapKey(tester, SignInKeys.movedContinue);
          await tester.pumpAndSettle();
          expect(find.text('app content'), findsOneWidget);
        },
      );
    }
  });

  group('add a device', () {
    testWidgets('recovery key opens the keys on the new device', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpenAfterSignIn: false);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      await _tapLabel(tester, 'Use another way');
      await _tapLabel(tester, 'Enter recovery key');
      await _enter(tester, AddDeviceKeys.secret, 'WRNG-WRNG-WRNG-WRNG');
      await _tapKey(tester, AddDeviceKeys.open);
      expect(
        find.text("That recovery key doesn't match this account."),
        findsOneWidget,
      );

      await _enter(tester, AddDeviceKeys.secret, _accountKey);
      await _tapKey(tester, AddDeviceKeys.open);

      expect(engine.called('AccountUnlockWithRecoveryKey'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('expired request offers Request again', (tester) async {
      final engine = _FakeEngine(
        bundleOpenAfterSignIn: false,
        approvalStates: const ['expired'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('This request expired'), findsOneWidget);
      expect(find.byKey(AddDeviceKeys.requestAgain), findsOneWidget);
    });

    testWidgets('a request that fails can be sent again on a small phone', (
      tester,
    ) async {
      final engine = _FakeEngine(
        bundleOpenAfterSignIn: false,
        approvalStates: const ['approved'],
      )..approvalFailures = 1;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text("Couldn't add this device"), findsOneWidget);
      expect(find.text('Your devices could not be reached.'), findsOneWidget);

      await _tapKey(tester, AddDeviceKeys.requestAgain);
      expect(find.byKey(AddDeviceKeys.number), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(find.text('app content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the wait goes on after a look at the other ways', (
      tester,
    ) async {
      final engine = _FakeEngine(
        bundleOpenAfterSignIn: false,
        approvalStates: const ['pending', 'approved'],
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      await _tapLabel(tester, 'Use another way');
      // Nothing changes the screen while the person is on another way.
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Open your backups'), findsOneWidget);
      expect(engine.called('AccountApprovalStatus'), isFalse);

      tester
          .widget<ToneGateBackButton>(
            find.descendant(
              of: find.byType(AddDeviceScreen),
              matching: find.byType(ToneGateBackButton),
            ),
          )
          .onBack();
      await tester.pump();
      expect(find.byKey(AddDeviceKeys.number), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(find.text('app content'), findsOneWidget);
      expect(engine.called('AccountSignOutThisDevice'), isFalse);
    });

    testWidgets('leaving keeps the session of a device already signed in', (
      tester,
    ) async {
      final engine = _FakeEngine(vaultExists: true)..signedIn = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final left = navigator.push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (_) => const AddDeviceScreen(signedInBefore: true),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await navigator.maybePop();
      await tester.pumpAndSettle();

      expect(await left, isFalse);
      expect(engine.called('AccountSignOutThisDevice'), isFalse);
      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('cancel signs this device out and goes back', (tester) async {
      final engine = _FakeEngine(bundleOpenAfterSignIn: false);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      // The arrow lays out past the phone viewport in tests, so call its handler.
      tester
          .widget<ToneGateBackButton>(
            find.descendant(
              of: find.byType(AddDeviceScreen),
              matching: find.byType(ToneGateBackButton),
            ),
          )
          .onBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(engine.called('AccountSignOutThisDevice'), isTrue);
      expect(find.byType(AddDeviceScreen), findsNothing);
      expect(find.text('app content'), findsNothing);
    });

    testWidgets('cancel opens the app when a sign-out would lose keys', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpenAfterSignIn: false)
        ..keysNotMoved = true;
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      tester
          .widget<ToneGateBackButton>(
            find.descendant(
              of: find.byType(AddDeviceScreen),
              matching: find.byType(ToneGateBackButton),
            ),
          )
          .onBack();
      await tester.pumpAndSettle();

      expect(find.byType(AddDeviceScreen), findsNothing);
      expect(find.text('app content'), findsOneWidget);
      expect(container.read(accountKeysMissingProvider), isTrue);
    });

    testWidgets('a password counts as typed, also with a space at its end', (
      tester,
    ) async {
      final engine = _FakeEngine(bundleOpenAfterSignIn: false);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Sign in');
      await _enter(tester, SignInKeys.email, _email);
      await _enter(tester, SignInKeys.password, _password);
      await _tapKey(tester, SignInKeys.continueButton);

      await _tapLabel(tester, 'Use another way');
      await _tapLabel(tester, 'Use password');
      await _enter(tester, AddDeviceKeys.secret, '$_password ');
      await _tapKey(tester, AddDeviceKeys.open);

      final sent = engine.calls.lastWhere(
        (c) => c.$1 == 'AccountUnlockWithPassword',
      );
      expect(sent.$2['accountPassword'], '$_password ');
    });
  });

  group('sign up', () {
    testWidgets('email code then recovery key; Continue only after the box', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpApp(tester, container);
      await _tapLabel(tester, 'Create account');

      await _enter(tester, SignUpKeys.email, _email);
      await _enter(tester, SignUpKeys.password, 'short');
      await _tapKey(tester, SignUpKeys.create);
      expect(
        find.text('Use at least 12 characters for your password.'),
        findsOneWidget,
      );

      await _enter(tester, SignUpKeys.password, _password);
      await _tapKey(tester, SignUpKeys.create);
      expect(find.text('Check your email'), findsOneWidget);

      await _enter(tester, SignUpKeys.code, '000000');
      await _tapKey(tester, SignUpKeys.verify);
      expect(
        find.text('The code could not be verified. Check it and try again.'),
        findsOneWidget,
      );

      await _enter(tester, SignUpKeys.code, _emailCode);
      await _tapKey(tester, SignUpKeys.verify);

      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(find.text(formatRecoveryKey(_accountKey)), findsOneWidget);
      expect(find.text('app content'), findsNothing);

      // A copied key leaves the clipboard soon, and the page says so.
      const clipboard = MethodChannel('org.syncter/clipboard');
      final messenger = tester.binding.defaultBinaryMessenger;
      Object? copied;
      messenger.setMockMethodCallHandler(clipboard, (call) async {
        copied = (call.arguments as Map)['text'];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(clipboard, null));
      await _tapLabel(tester, 'Copy');
      expect(copied, _accountKey);
      expect(find.text('Copied for 1 minute'), findsOneWidget);

      await _tapKey(tester, const ValueKey('recovery-key-continue'));
      expect(engine.called('AccountConfirmRecoveryKeySaved'), isFalse);

      await _tapKey(tester, const ValueKey('recovery-key-saved'));
      await _tapKey(tester, const ValueKey('recovery-key-continue'));
      await tester.pumpAndSettle();

      expect(engine.called('AccountConfirmRecoveryKeySaved'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });
  });

  testWidgets('a sign-up left at the email code still allows no account', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final container = _container(engine);
    addTearDown(container.dispose);
    await _pumpApp(tester, container);
    await _tapLabel(tester, 'Create account');
    await _enter(tester, SignUpKeys.email, _email);
    await _enter(tester, SignUpKeys.password, _password);
    await _tapKey(tester, SignUpKeys.create);
    expect(find.text('Check your email'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await _tapLabel(tester, 'Use without an account');

    expect(engine.signedIn, isFalse);
    expect(find.text('Save your recovery key'), findsOneWidget);
  });

  group('logs', () {
    testWidgets('no password, code or recovery key reaches a log', (
      tester,
    ) async {
      final logs = <String>[];
      final original = debugPrint;
      // Restored before the framework checks the debug variables.
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      try {
        final engine = _FakeEngine(mfa: true);
        final container = _container(engine);
        addTearDown(container.dispose);
        await _pumpApp(tester, container);
        await _tapLabel(tester, 'Sign in');
        await _enter(tester, SignInKeys.email, _email);
        await _enter(tester, SignInKeys.password, _badPassword);
        await _tapKey(tester, SignInKeys.continueButton);
        await _enter(tester, SignInKeys.password, _password);
        await _tapKey(tester, SignInKeys.continueButton);
        await _enter(tester, SecondStepKeys.code, _mfaCode);
        await _tapKey(tester, SecondStepKeys.verify);
      } finally {
        debugPrint = original;
      }

      final text = logs.join('\n');
      expect(text, isNot(contains(_password)));
      expect(text, isNot(contains(_badPassword)));
      expect(text, isNot(contains(_mfaCode)));
      expect(text, isNot(contains(_accountKey)));
    });
  });
}
