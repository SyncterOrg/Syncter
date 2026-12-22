import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/command_palette.dart';

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

List<PaletteCommand> _commands(List<String> invoked) => [
  PaletteCommand(
    id: 'sync-now',
    label: 'Sync now',
    category: 'Sync',
    glyph: 'refresh-ccw',
    keywords: const ['sync'],
    onInvoke: () => invoked.add('sync-now'),
  ),
  PaletteCommand(
    id: 'settings',
    label: 'Open settings',
    category: 'Navigate',
    glyph: 'settings',
    keywords: const ['preferences'],
    shortcut: 'Ctrl+,',
    onInvoke: () => invoked.add('settings'),
  ),
  PaletteCommand(
    id: 'browse',
    label: 'Browse photos',
    category: 'Backups',
    glyph: 'folder-open',
    keywords: const ['files'],
    onInvoke: () => invoked.add('browse'),
  ),
];

Future<void> _pump(
  WidgetTester tester,
  List<PaletteCommand> commands, {
  VoidCallback? onDismiss,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(),
      home: Scaffold(
        body: CommandPalette(commands: commands, onDismiss: onDismiss),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('palette groups commands and filters by label, category and '
      'keyword', (tester) async {
    final invoked = <String>[];
    await _pump(tester, _commands(invoked));

    expect(find.text('Type a command...'), findsOneWidget);
    expect(find.text('Sync'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('Backups'), findsOneWidget);
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.text('Open settings'), findsOneWidget);
    expect(find.text('Browse photos'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'photos');
    await tester.pump();
    expect(find.text('Browse photos'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);

    await tester.enterText(find.byType(TextField), 'preferences');
    await tester.pump();
    expect(find.text('Open settings'), findsOneWidget);
    expect(find.text('Browse photos'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump();
    expect(find.text('No matching commands'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    expect(invoked, ['sync-now']);
  });

  testWidgets('keyboard arrows move the selection, Enter invokes and Escape '
      'dismisses', (tester) async {
    final invoked = <String>[];
    var dismissed = 0;
    await _pump(tester, _commands(invoked), onDismiss: () => dismissed++);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(invoked, ['settings']);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(dismissed, 1);
  });
}
