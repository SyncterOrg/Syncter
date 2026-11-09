import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/presentation/vault_create_screen.dart';
import 'package:syncter/src/features/account/presentation/vault_gate.dart';
import 'package:syncter/src/features/account/presentation/vault_unlock_screen.dart';

import 'vault_test_harness.dart';

void main() {
  for (final size in vaultTestSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('VaultGate gates app content until the vault unlocks $label', (
      tester,
    ) async {
      final vault = await newVaultService();
      await pumpVaultScreen(
        tester,
        vault: vault,
        screen: const VaultGate(child: Text('app content')),
        size: size,
      );

      expect(find.byType(VaultCreateScreen), findsOneWidget);
      expect(find.text('app content'), findsNothing);

      await vaultController(tester).createAccount(password: vaultTestPassword);
      await tester.pump();

      expect(find.text('app content'), findsOneWidget);
      expect(find.byType(VaultCreateScreen), findsNothing);

      vaultController(tester).lock();
      await tester.pump();

      expect(find.byType(VaultUnlockScreen), findsOneWidget);
      expect(find.text('app content'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
