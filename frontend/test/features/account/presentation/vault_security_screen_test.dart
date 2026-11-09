import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/features/account/presentation/vault_keys.dart';
import 'package:syncter/src/features/account/presentation/vault_recovery_kit_screen.dart';
import 'package:syncter/src/features/account/presentation/vault_security_screen.dart';

import 'vault_test_harness.dart';

void main() {
  for (final size in vaultTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    group('VaultSecurityScreen $label', () {
      testWidgets('shows status, changes the password and locks', (
        tester,
      ) async {
        final vault = await newVaultService();
        await vault.create(password: vaultTestPassword);
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultSecurityScreen(),
          size: size,
        );

        expect(find.text('Unlocked'), findsOneWidget);
        expect(
          find.text('Not set up. You can add one anytime.'),
          findsOneWidget,
        );

        await enterVaultText(
          tester,
          VaultKeys.securityNewPassword,
          vaultTestNewPassword,
        );
        await enterVaultText(
          tester,
          VaultKeys.securityConfirmPassword,
          vaultTestNewPassword,
        );
        await tapVaultKey(tester, VaultKeys.securityChangePassword);
        await pumpUntil(
          tester,
          () => find.text('Password changed.').evaluate().isNotEmpty,
          reason: 'The password change did not complete.',
        );

        expect(find.text('Password changed.'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tapVaultKey(tester, VaultKeys.securityLock);
        await tester.pump();

        expect(vault.status, VaultStatus.locked);
        expect(find.text('Locked'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('adds and removes a recovery code', (tester) async {
        final vault = await newVaultService();
        await vault.create(password: vaultTestPassword);
        await pumpVaultScreen(
          tester,
          vault: vault,
          screen: const VaultSecurityScreen(),
          size: size,
        );

        await tapVaultKey(tester, VaultKeys.securityRecoveryAction);
        await pumpUntil(
          tester,
          () => find.byType(VaultRecoveryKitScreen).evaluate().isNotEmpty,
          reason: 'Enabling recovery did not show the kit.',
        );

        expect(vault.hasRecovery, isTrue);
        expect(vaultController(tester).pendingRecoveryCode, isNotNull);

        await tapVaultKey(tester, VaultKeys.recoverySaved);
        await tapVaultKey(tester, VaultKeys.recoveryContinue);
        await tester.pumpAndSettle();

        expect(find.byType(VaultRecoveryKitScreen), findsNothing);
        expect(find.text('Set up. Keep it somewhere safe.'), findsOneWidget);

        await tapVaultKey(tester, VaultKeys.securityRecoveryAction);
        await pumpUntil(
          tester,
          () => find.text('Remove recovery code?').evaluate().isNotEmpty,
          reason: 'The remove confirmation did not open.',
        );
        await tester.tap(find.byKey(VaultKeys.securityConfirmRemove));
        await pumpUntil(
          tester,
          () => find
              .text('Not set up. You can add one anytime.')
              .evaluate()
              .isNotEmpty,
          reason: 'Removing the recovery code did not update the status.',
        );

        expect(vault.hasRecovery, isFalse);
        expect(
          find.text('Not set up. You can add one anytime.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });
  }
}
