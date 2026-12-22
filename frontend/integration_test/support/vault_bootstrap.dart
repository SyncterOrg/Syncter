import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const integrationVaultPassword = 'integration-account-password-123';

/// Passes the local vault gate on a fresh or existing test install.
///
/// A fresh install offers the first-run choice: "Use without an account"
/// makes the vault silently and shows the recovery key screen: tick "I saved my recovery key" and tap Continue. An old password
/// vault asks for its password once, then shows the recovery key screen too.
Future<void> ensureIntegrationVault(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (find.text('Welcome to Syncter').evaluate().isNotEmpty) {
      // First run: go without an account, which makes the vault silently.
      await tester.tap(find.text('Use without an account'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      continue;
    }
    if (find.text('Save your recovery key').evaluate().isNotEmpty) {
      await _passRecoveryKeyScreen(tester);
      return;
    }
    if (find.text('Update your vault').evaluate().isNotEmpty) {
      await _enterSecret(tester, integrationVaultPassword);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Update vault'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      continue;
    }
    if (find.text('Open your vault').evaluate().isNotEmpty) {
      fail(
        'The vault on this test install needs its recovery key. '
        'Use a fresh install for integration runs.',
      );
    }
    if (find.text('Set up your first backup').evaluate().isNotEmpty ||
        find.text('Backup').evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Vault gate did not appear or unlock in time.');
}

Future<void> _passRecoveryKeyScreen(WidgetTester tester) async {
  final saved = find.byKey(const ValueKey('recovery-key-saved'));
  await tester.ensureVisible(saved);
  await tester.tap(saved);
  await tester.pump(const Duration(milliseconds: 300));
  final continueButton = find.byKey(const ValueKey('recovery-key-continue'));
  await tester.ensureVisible(continueButton);
  await tester.tap(continueButton);
  await tester.pumpAndSettle(const Duration(milliseconds: 500));
}

Future<void> _enterSecret(WidgetTester tester, String text) async {
  final field = find.byType(EditableText).first;
  await enterTextReliably(tester, field, text);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
}

/// [WidgetTester.enterText], then the field's controller when the text did
/// not arrive: under `flutter drive --profile` the test text input does not
/// reach the app's fields.
Future<void> enterTextReliably(
  WidgetTester tester,
  Finder field,
  String text,
) async {
  await tester.enterText(field, text);
  await tester.pump();
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
    matchRoot: true,
  );
  for (final element in editable.evaluate()) {
    final controller = (element.widget as EditableText).controller;
    if (controller.text != text) controller.text = text;
  }
  await tester.pump();
}
