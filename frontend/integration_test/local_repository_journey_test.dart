import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncter/main.dart' as app;

import 'support/vault_bootstrap.dart';

/// Manual end-to-end verification: creates a real local repository through the
/// UI, then walks the main destinations. Run on a device/emulator with:
///
///   flutter test integration_test/local_repository_journey_test.dart -d `device-id`
///
/// This intentionally writes a repository into the app's sandbox; use a test
/// device or clear app data afterwards.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('create a local repository and visit every destination', (
    tester,
  ) async {
    final directory = await getApplicationDocumentsDirectory();
    final repoPath = '${directory.path}/verify-repo';

    await app.main();
    await tester.pump();
    await ensureIntegrationVault(tester);

    await _waitFor(tester, find.text('Set up your first backup.'));
    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    await _waitFor(tester, find.text('Create backup location'));

    final fields = find.byType(TextField);
    expect(fields, findsOneWidget);
    await tester.enterText(fields.first, repoPath);
    await tester.pump();

    await tester.tap(find.text('Create'));
    await tester.pump();

    // Restic has to initialise the repository on disk.
    await _waitFor(
      tester,
      find.text('Repositories'),
      timeout: const Duration(minutes: 3),
    );

    await _waitFor(tester, find.textContaining('verify-repo'));
    expect(find.textContaining('verify-repo'), findsOneWidget);

    // Repository detail.
    await tester.tap(find.textContaining('verify-repo').first);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('Versions'), findsWidgets);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();

    // Destinations via the shell.
    for (final destination in ['Backup', 'Restore', 'Settings']) {
      await tester.tap(find.text(destination).last);
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  final visible = find
      .byType(Text)
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .take(30)
      .join(' | ');
  fail('Timed out waiting for $finder. Visible: $visible');
}
