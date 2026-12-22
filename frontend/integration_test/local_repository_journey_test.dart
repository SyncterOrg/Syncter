import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncter/main.dart' as app;
import 'package:syncter/src/core/widgets/quiet_ui.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';

import 'support/temp_app_data.dart';
import 'support/vault_bootstrap.dart';

/// Manual end-to-end verification: creates a real local repository through the
/// UI, then walks the main destinations. Run on a device/emulator with:
///
///   flutter test integration_test/local_repository_journey_test.dart -d `device-id`
///
/// The app data and repository live in a temporary folder created for the
/// run, so the person's real app data is not touched.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('create a local repository and visit every destination', (
    tester,
  ) async {
    await useTemporaryAppData();
    final directory = await getApplicationDocumentsDirectory();
    final repoPath = '${directory.path}/verify-repo';

    await app.main();
    await tester.pump();
    await ensureIntegrationVault(tester);

    // A rerun on the same device finds verify-repo already set up and opens
    // on the Backup tab (no versions yet).
    final firstRun = find.text('Set up your first backup');
    await _waitForAny(tester, [firstRun, find.byType(ThreeTabShell)]);
    if (firstRun.evaluate().isNotEmpty) {
      await tester.tap(find.text('Set up'));
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      await _waitFor(tester, find.text('Create backup location'));

      final fields = find.byType(TextField);
      expect(fields, findsOneWidget);
      await tester.enterText(fields.first, repoPath);
      await tester.pump();

      await tester.tap(find.text('CREATE'));
      await tester.pump();

      // Steps 2 and 3 (what, how often) follow; this journey skips them.
      await _waitFor(
        tester,
        find.text('What should we back up?'),
        timeout: const Duration(minutes: 3),
      );
      expect(find.textContaining('Step 2 of 3'), findsOneWidget);
      // The actions appear once the saved plan has loaded.
      await _waitFor(tester, find.text('Skip for now'));
      await tester.ensureVisible(find.text('Skip for now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();
      await _waitFor(tester, find.byType(ThreeTabShell));
    }

    // Files lists the backup as a place. Before the first backup there is
    // nothing to open in it.
    await _openTab(tester, 'Files');
    final place = find.text('verify-repo').hitTestable();
    await _waitFor(tester, place);
    await tester.tap(place);
    await _waitFor(tester, find.text('No versions found.'));

    await _openTab(tester, 'Settings');
    expect(find.text('Recovery key').hitTestable(), findsOneWidget);

    await _openTab(tester, 'Backup');
    // On a phone the row names the device, elsewhere the backup. The tappable
    // row announces itself as "Open <name>, This device".
    final repositoryRow = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          RegExp(r'^Open .+, This device$')
              .hasMatch(widget.properties.label ?? ''),
      description: 'verify-repo row',
    );
    await tester.scrollUntilVisible(
      repositoryRow,
      200,
      scrollable: find.descendant(
        of: find.byType(DashboardScreen),
        matching: find.byType(Scrollable),
      ),
    );
    // The list builds rows past its viewport (cache extent), so "found" is not
    // "on screen" on short phones; scroll the row fully into view.
    await tester.ensureVisible(repositoryRow);
    await tester.pumpAndSettle();
    await tester.tap(repositoryRow);
    await _waitFor(tester, find.byTooltip('Backup settings'));
    // The page grows out of the row; wait until the button stands still.
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Backup settings'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);

    await tester.tap(find.byType(QuietBackRow).hitTestable());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Backup settings'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openTab(tester, 'Files');
    expect(place, findsOneWidget);

    // The Backup detail page survived the tab switch. One system back press
    // returns to the Backup home. (Back on a tab root exits the app on
    // Android, so this journey never presses it there.)
    await _openTab(tester, 'Backup');
    expect(find.byTooltip('Backup settings').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Backup settings'), findsNothing);
    expect(find.byType(DashboardScreen).hitTestable(), findsOneWidget);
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

Future<void> _waitForAny(WidgetTester tester, List<Finder> finders) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finders.any((finder) => finder.evaluate().isNotEmpty)) return;
  }
  final visible = find
      .byType(Text)
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .take(30)
      .join(' | ');
  fail('Timed out waiting for ${finders.join(' or ')}. Visible: $visible');
}
