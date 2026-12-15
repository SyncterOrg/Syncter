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

        await tester.tap(find.text('Change password'));
        await tester.pumpAndSettle();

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

        await tester.tap(find.text('CANCEL').last);
        await tester.pumpAndSettle();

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
        await tester.pump();

        // D-01 is an A3 undo: the row changes at once and the commit waits
        // for the five-second toast to expire.
        expect(find.text('Recovery code removed'), findsOneWidget);
        expect(
          find.text('Not set up. You can add one anytime.'),
          findsOneWidget,
        );
        expect(vault.hasRecovery, isTrue);

        await tester.pump(const Duration(seconds: 5));
        await pumpUntil(
          tester,
          () => !vault.hasRecovery,
          reason: 'Removing the recovery code did not commit.',
        );

        expect(vault.hasRecovery, isFalse);
        expect(
          find.text('Not set up. You can add one anytime.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('undo keeps the recovery code', (tester) async {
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
        await tapVaultKey(tester, VaultKeys.recoverySaved);
        await tapVaultKey(tester, VaultKeys.recoveryContinue);
        await tester.pumpAndSettle();

        await tapVaultKey(tester, VaultKeys.securityRecoveryAction);
        await tester.pump();
        expect(find.text('Recovery code removed'), findsOneWidget);

        await tester.tap(find.text('UNDO'));
        await tester.pump(const Duration(milliseconds: 300));

        expect(vault.hasRecovery, isTrue);
        expect(find.text('Set up. Keep it somewhere safe.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('removal commits once after leaving the screen', (
        tester,
      ) async {
        final vault = await newVaultService();
        await vault.create(password: vaultTestPassword);
        await pumpPushedVaultScreen(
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
        await tapVaultKey(tester, VaultKeys.recoverySaved);
        await tapVaultKey(tester, VaultKeys.recoveryContinue);
        await tester.pumpAndSettle();

        await tapVaultKey(tester, VaultKeys.securityRecoveryAction);
        await tester.pump();
        expect(find.text('Recovery code removed'), findsOneWidget);
        expect(vault.hasRecovery, isTrue);

        // Leaving the screen during the undo window must still commit the
        // confirmed removal when the toast expires.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(VaultSecurityScreen), findsNothing);

        await tester.pump(const Duration(seconds: 5));
        await pumpUntil(
          tester,
          () => !vault.hasRecovery,
          reason: 'Leaving the screen dropped the recovery-code removal.',
        );

        await tester.pump(const Duration(seconds: 5));
        expect(vault.hasRecovery, isFalse);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
