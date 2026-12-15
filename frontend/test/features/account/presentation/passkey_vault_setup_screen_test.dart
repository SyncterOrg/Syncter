import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/passkey_vault_service.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/features/account/presentation/passkey_vault_setup_screen.dart';

import 'vault_test_harness.dart';

class _FakePasskeyService extends PasskeyVaultService {
  _FakePasskeyService(this.secret);

  final List<int> secret;

  @override
  Future<PasskeyRegistration> create({required String rpId}) async {
    return PasskeyRegistration(
      credentialId: 'cred-test',
      rpId: rpId,
      prfSalt: 'salt-test',
      secret: secret,
    );
  }
}

void main() {
  testWidgets('creates a passkey-only vault', (tester) async {
    final secret = List<int>.generate(32, (index) => index + 2);
    final vault = await newVaultService();

    await pumpVaultScreen(
      tester,
      vault: vault,
      screen: const PasskeyVaultSetupScreen(),
      size: const Size(390, 844),
      overrides: [
        passkeyVaultServiceProvider.overrideWithValue(
          _FakePasskeyService(secret),
        ),
      ],
    );

    await tester.tap(find.text('CREATE PASSKEY VAULT'));
    await pumpUntil(
      tester,
      () => vault.status == VaultStatus.unlocked && vault.hasPasskey,
      reason: 'The passkey vault was not created.',
    );

    expect(vault.hasPasskey, isTrue);
    expect(vault.passkey?.credentialId, 'cred-test');
    expect(vaultGateState(tester), VaultGateState.unlocked);
    expect(tester.takeException(), isNull);
  });
}
