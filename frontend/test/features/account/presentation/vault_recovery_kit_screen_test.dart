import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/account/presentation/vault_keys.dart';
import 'package:syncter/src/features/account/presentation/vault_recovery_kit_screen.dart';

import 'vault_test_harness.dart';

void main() {
  const code = 'M3NK-7Q2M-9XBD-4TR6-WP8F-K2ZJ-5RHN-3VYT-6C9E';

  testWidgets('shows the code grouped on two lines and blocks back', (
    tester,
  ) async {
    final vault = await newVaultService();
    await pumpVaultScreen(
      tester,
      vault: vault,
      screen: const VaultRecoveryKitScreen(code: code),
      size: const Size(390, 844),
    );

    expect(
      find.text('M3NK-7Q2M-9XBD-4TR6-WP8F\nK2ZJ-5RHN-3VYT-6C9E'),
      findsOneWidget,
    );
    expect(primaryButtonEnabled(tester, VaultKeys.recoveryContinue), isFalse);

    await tapVaultKey(tester, VaultKeys.recoverySaved);
    expect(primaryButtonEnabled(tester, VaultKeys.recoveryContinue), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('copy failure shows the error toast', (tester) async {
    final vault = await newVaultService();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'pasteboard');
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await pumpVaultScreen(
      tester,
      vault: vault,
      screen: const VaultRecoveryKitScreen(code: code),
      size: const Size(390, 844),
    );

    await tapVaultKey(tester, VaultKeys.recoveryCopy);
    await tester.pump();

    expect(
      find.text('Could not copy. Select the code and copy it by hand.'),
      findsOneWidget,
    );
    final toast = tester.widget<ToneToast>(find.byType(ToneToast));
    expect(toast.role, ToneRole.rose);
    expect(toast.icon, 'circle-alert');
    expect(tester.takeException(), isNull);
  });
}
