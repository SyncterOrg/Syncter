import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/presentation/vault_keys.dart';

const integrationVaultPassword = 'integration-account-password-123';

/// Passes the local vault gate on a fresh or existing test install.
Future<void> ensureIntegrationVault(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (find.byKey(VaultKeys.createPassword).evaluate().isNotEmpty) {
      await tester.enterText(
        find.byKey(VaultKeys.createPassword),
        integrationVaultPassword,
      );
      await tester.enterText(
        find.byKey(VaultKeys.createConfirm),
        integrationVaultPassword,
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(VaultKeys.createSubmit));
      await tester.tap(find.byKey(VaultKeys.createSubmit));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      return;
    }
    if (find.byKey(VaultKeys.unlockPassword).evaluate().isNotEmpty) {
      await tester.enterText(
        find.byKey(VaultKeys.unlockPassword),
        integrationVaultPassword,
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(VaultKeys.unlockSubmit));
      await tester.tap(find.byKey(VaultKeys.unlockSubmit));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      return;
    }
    if (find.text('Set up your first backup.').evaluate().isNotEmpty ||
        find.text('Repositories').evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Vault gate did not appear or unlock in time.');
}
