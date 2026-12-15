import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/account/presentation/vault_create_screen.dart';
import 'package:syncter/src/features/account/presentation/vault_keys.dart';
import 'package:syncter/src/features/account/presentation/vault_recovery_kit_screen.dart';

import 'vault_test_harness.dart';

void main() {
  for (final size in vaultTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('VaultCreateScreen $label', () {
      testWidgets('validates password length and confirmation inline', (
        tester,
      ) async {
        final vault = await newVaultService();
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultCreateScreen(),
          size: size,
        );

        await enterVaultText(tester, VaultKeys.createPassword, 'short');
        await enterVaultText(tester, VaultKeys.createConfirm, 'short');
        await tapVaultKey(tester, VaultKeys.createSubmit);

        expect(find.text('Use at least 12 characters.'), findsOneWidget);
        expect(vault.status, VaultStatus.uninitialized);
        expect(tester.takeException(), isNull);

        await enterVaultText(
          tester,
          VaultKeys.createPassword,
          vaultTestPassword,
        );
        await enterVaultText(
          tester,
          VaultKeys.createConfirm,
          '${vaultTestPassword}x',
        );
        await tapVaultKey(tester, VaultKeys.createSubmit);

        expect(find.text("Passwords don't match."), findsOneWidget);
        expect(vault.status, VaultStatus.uninitialized);
        expect(tester.takeException(), isNull);
      });

      testWidgets('fields keep their 52 px box and text across focus', (
        tester,
      ) async {
        final vault = await newVaultService();
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultCreateScreen(),
          size: size,
        );

        // The drawn field box is the designed 52 px, not just its paint.
        expect(tester.getSize(find.byKey(VaultKeys.createPassword)).height, 52);

        // Focusing paints the dot halo without rebuilding the editable field,
        // so text typed after another control took focus still arrives.
        await tapVaultKey(tester, VaultKeys.createRecovery);
        await enterVaultText(
          tester,
          VaultKeys.createPassword,
          vaultTestPassword,
        );
        await enterVaultText(
          tester,
          VaultKeys.createConfirm,
          vaultTestPassword,
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(VaultKeys.createPassword))
              .controller
              ?.text,
          vaultTestPassword,
        );
        expect(
          tester
              .widget<TextFormField>(find.byKey(VaultKeys.createConfirm))
              .controller
              ?.text,
          vaultTestPassword,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('creates a password-only account by default', (tester) async {
        final vault = await newVaultService();
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultCreateScreen(),
          size: size,
        );

        final checkbox = tester.widget<Checkbox>(
          find.byKey(VaultKeys.createRecovery),
        );
        expect(checkbox.value, isFalse);

        await enterVaultText(
          tester,
          VaultKeys.createPassword,
          vaultTestPassword,
        );
        await enterVaultText(
          tester,
          VaultKeys.createConfirm,
          vaultTestPassword,
        );
        await tapVaultKey(tester, VaultKeys.createSubmit);
        await pumpUntil(
          tester,
          () => vault.status == VaultStatus.unlocked,
          reason: 'The password-only account was not created.',
        );

        expect(vaultGateState(tester), VaultGateState.unlocked);
        expect(vault.hasRecovery, isFalse);
        expect(vault.record!.recoveryEnvelope, isNull);
        expect(find.byType(VaultRecoveryKitScreen), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('shows the one-time recovery kit when requested', (
        tester,
      ) async {
        final vault = await newVaultService();
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultCreateScreen(),
          size: size,
        );

        await tapVaultKey(tester, VaultKeys.createRecovery);
        expect(
          tester.widget<Checkbox>(find.byKey(VaultKeys.createRecovery)).value,
          isTrue,
        );

        await enterVaultText(
          tester,
          VaultKeys.createPassword,
          vaultTestPassword,
        );
        await enterVaultText(
          tester,
          VaultKeys.createConfirm,
          vaultTestPassword,
        );
        await tapVaultKey(tester, VaultKeys.createSubmit);
        await pumpUntil(
          tester,
          () => find.byType(VaultRecoveryKitScreen).evaluate().isNotEmpty,
          reason: 'The recovery kit was not shown.',
        );

        expect(vault.hasRecovery, isTrue);
        expect(vaultGateState(tester), VaultGateState.unlocked);

        final code = vaultController(tester).pendingRecoveryCode;
        expect(code, isNotNull);
        final groups = code!.split('-');
        final grouped = groups.length > 5
            ? '${groups.take(5).join('-')}\n${groups.skip(5).join('-')}'
            : code;
        expect(find.text(grouped), findsOneWidget);
        expect(find.textContaining('only way back'), findsOneWidget);
        expect(
          find.text(
            'This is the only way back if you forget your Syncter password. '
            "Syncter can't reset it.",
          ),
          findsOneWidget,
        );
        expect(
          primaryButtonEnabled(tester, VaultKeys.recoveryContinue),
          isFalse,
        );

        await tapVaultKey(tester, VaultKeys.recoverySaved);
        expect(
          primaryButtonEnabled(tester, VaultKeys.recoveryContinue),
          isTrue,
        );

        mockClipboard(tester);
        await tapVaultKey(tester, VaultKeys.recoveryCopy);
        await pumpUntil(
          tester,
          () => find.text('Copied').evaluate().isNotEmpty,
          reason: 'The copy action did not confirm.',
        );
        expect(find.text('Copied'), findsOneWidget);

        await tapVaultKey(tester, VaultKeys.recoveryContinue);
        await tester.pumpAndSettle();

        expect(find.byType(VaultRecoveryKitScreen), findsNothing);
        expect(vaultController(tester).pendingRecoveryCode, isNull);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
