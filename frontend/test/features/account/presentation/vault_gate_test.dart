import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/vault/engine_vault.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/recovery_key_screen.dart';
import 'package:syncter/src/features/account/presentation/recovery_key_settings_screen.dart';
import 'package:syncter/src/features/account/presentation/vault_gate.dart';
import 'package:syncter/src/features/account/presentation/vault_gate_screens.dart';

const _firstKey = 'ABCD-EFGH-JKMN-PQRS-TUVW-XYZ2-3456-7889';
const _renewedKey = 'QWER-TYUI-OPAS-DFGH-JKLZ-XCVB-NM23-4567';
const _accountPassword = 'account-password-for-test-only';

/// A fake engine that keeps vault state the way the real one does, and
/// records every export and input the app sends.
class _FakeVaultEngine {
  _FakeVaultEngine({
    required this.exists,
    required this.kind,
    required this.open,
    this.acceptedRecoveryKey,
    this.acceptedPassword,
  });

  bool exists;
  String kind;
  bool open;
  final String? acceptedRecoveryKey;
  final String? acceptedPassword;

  /// What opening with the device key throws, while the key store is not ready.
  Object? openThrows;
  String nextRecoveryKey = _firstKey;
  final List<(String, Map<String, dynamic>)> calls = [];

  Map<String, dynamic> _ok([Map<String, dynamic>? data]) => {
    'success': true,
    'data': data ?? <String, dynamic>{},
  };

  Map<String, dynamic> _fail(String code) => {
    'success': false,
    'error': 'engine refused',
    'code': code,
  };

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    switch (export) {
      case 'VaultStatus':
        return _ok({
          'exists': exists,
          'kind': exists ? kind : '',
          'open': open,
          'deviceKeyPresent': false,
        });
      case 'VaultCreateLocal':
        exists = true;
        kind = 'passwordless';
        open = true;
        return _ok({'recoveryKey': _firstKey});
      case 'VaultConfirmRecoveryKeySaved':
        return _ok();
      case 'VaultSetAside':
        exists = false;
        return _ok();
      case 'VaultOpenWithDeviceKey':
        if (openThrows case final error?) throw error;
        return open ? _ok() : _fail('DEVICE_KEY_MISSING');
      case 'VaultReopenWithRecoveryKey':
        if (input['recoveryKey'] == acceptedRecoveryKey) {
          open = true;
          return _ok();
        }
        return _fail('recovery_key_wrong');
      case 'VaultConvertPasswordVault':
        if (input['accountPassword'] != acceptedPassword) {
          return _fail('password_wrong');
        }
        kind = 'passwordless';
        open = true;
        return _ok({'recoveryKey': _firstKey});
      case 'AccountStatus':
        return _ok({'vaultOpen': open, 'signedIn': false});
      case 'VaultRenewRecoveryKey':
        return _ok({'recoveryKey': _renewedKey});
    }
    return _fail('UNKNOWN_EXPORT');
  }

  bool called(String export) => calls.any((c) => c.$1 == export);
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

ProviderContainer _container(_FakeVaultEngine engine) {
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

Future<void> _pumpGate(WidgetTester tester, ProviderContainer container) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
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
Future<void> _tapButton(WidgetTester tester, String label) async {
  final button = find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ?? '').toUpperCase() == label.toUpperCase(),
  );
  await tester.ensureVisible(button);
  await tester.tap(button);
}

Future<void> _chooseWithoutAccount(WidgetTester tester) async {
  await tester.tap(find.text('Use without an account'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _typeSecret(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).first, text);
  await tester.pump();
}

void main() {
  group('first setup', () {
    testWidgets('makes the vault silently and shows the recovery key first', (
      tester,
    ) async {
      final engine = _FakeVaultEngine(exists: false, kind: '', open: false);
      final container = _container(engine);
      addTearDown(container.dispose);

      await _pumpGate(tester, container);
      expect(find.text('Welcome to Syncter'), findsOneWidget);
      await _chooseWithoutAccount(tester);

      expect(engine.called('VaultCreateLocal'), isTrue);
      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(find.text(formatRecoveryKey(_firstKey)), findsOneWidget);
      expect(find.text('app content'), findsNothing);
    });

    testWidgets('Continue does nothing until the saved box is ticked', (
      tester,
    ) async {
      final engine = _FakeVaultEngine(exists: false, kind: '', open: false);
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpGate(tester, container);
      await _chooseWithoutAccount(tester);

      await tester.tap(find.byKey(const ValueKey('recovery-key-continue')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(engine.called('VaultConfirmRecoveryKeySaved'), isFalse);
      expect(find.text('app content'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('recovery-key-saved')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('recovery-key-continue')));
      await tester.pumpAndSettle();

      expect(engine.called('VaultConfirmRecoveryKeySaved'), isTrue);
      expect(find.text('app content'), findsOneWidget);
    });
  });

  group('reopening', () {
    testWidgets('a device that lost its key opens with the recovery key', (
      tester,
    ) async {
      final engine = _FakeVaultEngine(
        exists: true,
        kind: 'passwordless',
        open: false,
        acceptedRecoveryKey: _firstKey,
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpGate(tester, container);

      expect(find.text('Open your vault'), findsOneWidget);
      expect(find.text('app content'), findsNothing);

      await _typeSecret(tester, 'WRNG-WRNG-WRNG-WRNG-WRNG-WRNG-WRNG-WRNG');
      await _tapButton(tester, 'Open vault');
      await tester.pumpAndSettle();
      expect(
        find.text("That recovery key doesn't match this vault."),
        findsOneWidget,
      );
      expect(find.text('app content'), findsNothing);

      await _typeSecret(tester, _firstKey);
      await _tapButton(tester, 'Open vault');
      await tester.pumpAndSettle();

      expect(find.text('app content'), findsOneWidget);
      final reopen = engine.calls.lastWhere(
        (c) => c.$1 == 'VaultReopenWithRecoveryKey',
      );
      expect(reopen.$2, {'recoveryKey': _firstKey});
    });

    testWidgets('an old password vault converts once and shows its key', (
      tester,
    ) async {
      final engine = _FakeVaultEngine(
        exists: true,
        kind: 'password',
        open: false,
        acceptedPassword: _accountPassword,
      );
      final container = _container(engine);
      addTearDown(container.dispose);
      final logs = <String>[];
      final previousPrint = debugPrint;
      debugPrint = (message, {int? wrapWidth}) => logs.add(message ?? '');
      addTearDown(() => debugPrint = previousPrint);
      await _pumpGate(tester, container);

      expect(find.text('Update your vault'), findsOneWidget);
      await _typeSecret(tester, _accountPassword);
      await _tapButton(tester, 'Update vault');
      await tester.pumpAndSettle();

      expect(engine.called('VaultConvertPasswordVault'), isTrue);
      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(find.text(formatRecoveryKey(_firstKey)), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recovery-key-saved')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('recovery-key-continue')));
      await tester.pumpAndSettle();
      expect(find.text('app content'), findsOneWidget);

      for (final line in logs) {
        expect(line, isNot(contains(_accountPassword)));
        expect(line, isNot(contains(_firstKey)));
      }
    });
  });

  group('a vault that does not open', () {
    _FakeVaultEngine locked() =>
        _FakeVaultEngine(exists: true, kind: 'passwordless', open: false);

    testWidgets('a key store that is not ready can be tried again', (
      tester,
    ) async {
      final engine = locked()..openThrows = PlatformException(code: 'locked');
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpGate(tester, container);

      expect(find.text('Open your vault'), findsOneWidget);
      expect(
        find.text(
          "Syncter couldn't open your vault. Try again, or enter your "
          'recovery key.',
        ),
        findsOneWidget,
      );

      engine
        ..openThrows = null
        ..open = true;
      await tester.tap(find.byKey(VaultLockedKeys.tryAgain));
      await tester.pumpAndSettle();

      expect(find.text('app content'), findsOneWidget);
    });

    testWidgets('a lost key offers no second try, only other ways in', (
      tester,
    ) async {
      final container = _container(locked());
      addTearDown(container.dispose);
      await _pumpGate(tester, container);

      expect(find.byKey(VaultLockedKeys.tryAgain), findsNothing);
      expect(find.byKey(VaultLockedKeys.useAccount), findsOneWidget);
    });

    testWidgets('starting again keeps the old vault and leads to first run', (
      tester,
    ) async {
      final engine = locked();
      final container = _container(engine);
      addTearDown(container.dispose);
      await _pumpGate(tester, container);
      // The smallest phone with larger text.
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();

      final link = find.byKey(VaultLockedKeys.useAccount);
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(engine.called('VaultSetAside'), isFalse);

      await tester.tap(find.byKey(VaultLockedKeys.confirmUseAccount));
      await tester.pumpAndSettle();

      expect(engine.called('VaultSetAside'), isTrue);
      expect(
        container.read(vaultGateControllerProvider),
        VaultGateState.uninitialized,
      );
      expect(find.text('Welcome to Syncter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Settings renews the recovery key and shows the new one', (
    tester,
  ) async {
    final engine = _FakeVaultEngine(
      exists: true,
      kind: 'passwordless',
      open: true,
    );
    final container = _container(engine);
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const RecoveryKeySettingsScreen(),
        ),
      ),
    );

    await _tapButton(tester, 'Renew recovery key');
    await tester.pumpAndSettle();

    expect(engine.called('VaultRenewRecoveryKey'), isTrue);
    expect(find.text(formatRecoveryKey(_renewedKey)), findsOneWidget);
    expect(find.text('Save your recovery key'), findsOneWidget);
  });
}
