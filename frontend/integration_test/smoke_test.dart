import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:syncter/main.dart' as app;
import 'package:syncter/src/core/widgets/three_tab_shell.dart';

import 'support/temp_app_data.dart';
import 'support/vault_bootstrap.dart';

/// Portable smoke journey for every Flutter target (Android, iOS, web, macOS,
/// Linux, Windows). It intentionally needs no sync server or target backend:
/// it proves the real app boots and that the local-first path opens.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('boots and opens the local backup path', (tester) async {
    await useTemporaryAppData();
    // Boot the real entrypoint so desktop-only setup (window_manager) runs
    // exactly as it does in production.
    await app.main();
    await tester.pump();
    await ensureIntegrationVault(tester);

    await _waitForAny(tester, [
      find.text('Set up your first backup'),
      find.byType(ThreeTabShell),
    ], const Duration(seconds: 90));

    if (find.text('Set up your first backup').evaluate().isNotEmpty) {
      expect(find.text('Cloud storage'), findsOneWidget);

      if (find.text('Set up').evaluate().isNotEmpty) {
        // Native: the device door opens the local setup sheet. Native file
        // dialogs are OS-owned, so the assertion stops at the app surface.
        await tester.tap(find.text('Set up'));
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        await _waitForAny(tester, [
          find.text('Create backup location'),
          find.text('Backup folder'),
        ], const Duration(seconds: 30));
      } else {
        // Web: local is unavailable; the cloud door remains the live path.
        expect(find.text('Not available in the browser.'), findsOneWidget);
        expect(find.text('Connect'), findsOneWidget);
      }
    } else {
      // A developer machine may already have repositories. The shell must
      // be mounted with the Files, Backup and Settings tabs.
      expect(find.byType(ThreeTabShell), findsOneWidget);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<void> _waitForAny(
  WidgetTester tester,
  List<Finder> finders,
  Duration timeout,
) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finders.any((finder) => finder.evaluate().isNotEmpty)) {
      return;
    }
  }
  final visible = find
      .byWidgetPredicate((widget) => widget is Text)
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .where((text) => text.trim().isNotEmpty)
      .take(40)
      .join(' | ');
  fail('Timed out after ${timeout.inSeconds}s. Visible text: $visible');
}
