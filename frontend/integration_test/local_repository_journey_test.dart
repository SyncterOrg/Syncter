import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncter/main.dart' as app;
import 'package:syncter/src/core/widgets/quiet_ui.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';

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

    // Wait for the new repository to load in Files.
    await _waitFor(
      tester,
      find.text('No files yet'),
      timeout: const Duration(minutes: 3),
    );

    await _openTab(tester, 'Settings');
    expect(find.text('Appearance').hitTestable(), findsOneWidget);

    await _openTab(tester, 'Backup');
    final repositoryRow = find.text('verify-repo');
    await tester.scrollUntilVisible(
      repositoryRow,
      200,
      scrollable: find.descendant(
        of: find.byType(DashboardScreen),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(repositoryRow);
    await _waitFor(tester, find.byTooltip('Backup settings'));
    await tester.tap(find.byTooltip('Backup settings'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);

    await tester.tap(find.byType(QuietBackRow).hitTestable());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Backup settings'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openTab(tester, 'Files');
    expect(find.text('No files yet').hitTestable(), findsOneWidget);
  }, timeout: const Timeout(Duration(minutes: 6)));
}

Future<void> _openTab(WidgetTester tester, String label) async {
  final tab = find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.button == true &&
        widget.properties.label == label,
    description: '$label tab',
  );
  await _waitFor(tester, tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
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
