import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/passkey_vault_service.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/presentation/vault_keys.dart';
import 'package:syncter/src/features/account/presentation/vault_unlock_screen.dart';

import 'vault_test_harness.dart';

void main() {
  mainPasskeyTests();
  for (final size in vaultTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('VaultUnlockScreen $label', () {
      testWidgets('rejects a wrong password and accepts the right one', (
        tester,
      ) async {
        final vault = await newVaultService();
        await vault.create(password: vaultTestPassword);
        vault.lock();

        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultUnlockScreen(),
          size: size,
        );

        await enterVaultText(
          tester,
          VaultKeys.unlockPassword,
          'wrong password',
        );
        await tapVaultKey(tester, VaultKeys.unlockSubmit);
        await pumpUntil(
          tester,
          () => find.textContaining('incorrect').evaluate().isNotEmpty,
          reason: 'No wrong-credential message was shown.',
        );

        expect(
          find.text('That password or recovery code is incorrect.'),
          findsOneWidget,
        );
        expect(find.textContaining('VaultException'), findsNothing);
        expect(vault.status, VaultStatus.locked);
        expect(vaultGateState(tester), VaultGateState.locked);
        expect(tester.takeException(), isNull);

        await enterVaultText(
          tester,
          VaultKeys.unlockPassword,
          vaultTestPassword,
        );
        await tapVaultKey(tester, VaultKeys.unlockSubmit);
        await pumpUntil(
          tester,
          () => vault.status == VaultStatus.unlocked,
          reason: 'The correct password did not unlock the vault.',
        );

        expect(vaultGateState(tester), VaultGateState.unlocked);
        expect(tester.takeException(), isNull);
      });

      testWidgets('switches to recovery mode and unlocks with the code', (
        tester,
      ) async {
        final vault = await newVaultService();
        final code = await vault.create(
          password: vaultTestPassword,
          withRecovery: true,
        );
        vault.lock();
        expect(code, isNotNull);

        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultUnlockScreen(),
          size: size,
        );

        expect(find.text('Use recovery code'), findsOneWidget);
        await tapVaultKey(tester, VaultKeys.unlockUseRecovery);

        expect(find.byKey(VaultKeys.unlockRecoveryCode), findsOneWidget);
        expect(find.text('UNLOCK WITH RECOVERY CODE'), findsOneWidget);

        final broken =
            code!.substring(0, code.length - 1) +
            (code.endsWith('0') ? '1' : '0');
        await enterVaultText(tester, VaultKeys.unlockRecoveryCode, broken);
        await tapVaultKey(tester, VaultKeys.unlockRecoverySubmit);
        await pumpUntil(
          tester,
          () => find
              .textContaining('recovery code is not valid')
              .evaluate()
              .isNotEmpty,
          reason: 'An invalid recovery code did not show an error.',
        );

        expect(vault.status, VaultStatus.locked);
        expect(tester.takeException(), isNull);

        await tapVaultKey(tester, VaultKeys.unlockUsePassword);
        expect(find.byKey(VaultKeys.unlockPassword), findsOneWidget);
        await tapVaultKey(tester, VaultKeys.unlockUseRecovery);

        await enterVaultText(tester, VaultKeys.unlockRecoveryCode, code);
        await tapVaultKey(tester, VaultKeys.unlockRecoverySubmit);
        await pumpUntil(
          tester,
          () => vault.status == VaultStatus.unlocked,
          reason: 'The recovery code did not unlock the vault.',
        );

        expect(vaultGateState(tester), VaultGateState.unlocked);
        expect(tester.takeException(), isNull);
      });
    });
  }
}

class _FakePasskeyVaultService extends PasskeyVaultService {
  _FakePasskeyVaultService(this.secret);

  final List<int> secret;

  @override
  Future<List<int>> authenticate(VaultPasskey passkey) async => secret;
}

void mainPasskeyTests() {
  for (final size in vaultTestSizes) {
    testWidgets(
      'VaultUnlockScreen ${size.width.toInt()}x${size.height.toInt()} unlocks with passkey',
      (tester) async {
        final secret = List<int>.generate(32, (index) => index + 1);
        final vault = await newVaultService();
        await vault.createWithPasskey(
          credentialId: 'cred-1',
          rpId: 'localhost',
          prfSalt: 'salt-1',
          secret: secret,
        );
        vault.lock();

        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultUnlockScreen(),
          size: size,
          overrides: [
            passkeyVaultServiceProvider.overrideWithValue(
              _FakePasskeyVaultService(secret),
            ),
          ],
        );

        await tester.tap(find.text('Use passkey'));
        await tester.pump();
        await pumpUntil(
          tester,
          () => vault.status == VaultStatus.unlocked,
          reason: 'Passkey unlock did not complete.',
        );
        expect(vaultGateState(tester), VaultGateState.unlocked);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
