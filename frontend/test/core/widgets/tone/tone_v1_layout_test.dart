import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/command_palette.dart';
import 'package:syncter/src/core/widgets/desktop_title_bar.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_checkbox.dart';
import 'package:syncter/src/core/widgets/tone/tone_choice_chip.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';

import '../../../support/text_fit.dart';

ThemeData _dark() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  testWidgets(
    'ToneCheckboxRow draws a 22 px box with 34 / 1 / 22 text offsets',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 300);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: _dark(),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(24),
              child: Align(
                alignment: Alignment.topLeft,
                child: ToneCheckboxRow(
                  value: false,
                  label: 'I saved it',
                  subtitle: 'Store it somewhere safe.',
                  onChanged: _noopToggle,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final row = tester.getRect(find.byType(ToneCheckboxRow));
      final label = tester.getRect(find.text('I saved it'));
      final subtitle = tester.getRect(find.text('Store it somewhere safe.'));
      final box = tester.getRect(find.byType(ToneCheckbox));
      expect(row.height, 44);
      expect(box.width, 22);
      expect(box.height, 22);
      expect(box.left - row.left, 0);
      expect(label.left - row.left, 34);
      expect(label.top - row.top, closeTo(1, 0.1));
      expect(subtitle.top - row.top, closeTo(22, 0.1));
    },
  );

  testWidgets('ToneChoiceChip uses the design width and 34 px label inset', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ToneChoiceChip(
              icon: 'plus',
              label: 'Pictures',
              onTap: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final chip = tester.getRect(find.byType(ToneChoiceChip));
    final label = tester.getRect(find.text('Pictures'));
    expect(chip.width, closeTo(8 * 7.2 + 46, 0.2));
    expect(chip.height, 32);
    expect(label.left - chip.left, 34);
  });

  testWidgets('ToneField value starts 16 px inside the field box', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'https://example.com');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: ToneField(
              controller: controller,
              label: 'Sync server address',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final field = tester.getRect(find.byType(TextField));
    final value = tester.getRect(find.text('https://example.com'));
    expect(value.left - field.left, 16);
  });

  testWidgets('ToneToast action centres and toast honours the design insets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(bottom: 18);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    await tester.pump();
    final hostContext = tester.element(find.byType(Scaffold));
    unawaited(
      showUndoToast(hostContext, message: 'Versions deleted', onCommit: () {}),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    final toast = tester.getRect(find.byType(ToneToast));
    final action = tester.getRect(find.text('UNDO'));
    expect(toast.bottom, 844 - 24);
    expect(action.center.dy, closeTo(toast.center.dy, 0.6));

    // Shell with tab bar, no pill.
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Builder(
          builder: (context) => ToneToastScope(
            tabBar: true,
            pillVisible: false,
            child: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.pump();
    final shellContext = tester.element(find.byType(Scaffold));
    unawaited(showUndoToast(shellContext, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - (18 + 84));

    // Shell with the pill visible: toast clears the pill by 16 px.
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Builder(
          builder: (context) => ToneToastScope(
            tabBar: true,
            pillVisible: true,
            child: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.pump();
    final pillContext = tester.element(find.byType(Scaffold));
    unawaited(showUndoToast(pillContext, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - (18 + 148));
  });

  testWidgets('Command palette matches the 640 x 752 design panel', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    const commands = [
      ('Backups', 'Back up now', 'Ctrl+N'),
      ('Backups', 'New backup', null),
      ('Backups', 'Refresh backups', 'Ctrl+R'),
      ('Backups', 'Recover files', null),
      ('Backups', 'Browse files', null),
      ('Backups', 'View backup activity', null),
      ('Backups', 'Clean up old versions', null),
      ('Navigate', 'Open settings', 'Ctrl+,'),
      ('Navigate', 'Go to Backups', null),
      ('Sync', 'Sync now', null),
      ('Sync', 'Review sync conflicts', null),
      ('Account', 'Sign out', null),
      ('Appearance', 'Switch to dark mode', null),
      ('Appearance', 'Switch to light mode', null),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark().copyWith(platform: TargetPlatform.macOS),
        home: CommandPalette(
          commands: [
            for (final c in commands)
              PaletteCommand(
                id: c.$2,
                label: c.$2,
                category: c.$1,
                glyph: 'circle',
                shortcut: c.$3,
                onInvoke: _noop,
              ),
          ],
        ),
      ),
    );
    await tester.pump();
    final panel = tester.getRect(
      find.byKey(const ValueKey('command.palette.panel')),
    );
    expect(panel, const Rect.fromLTRB(400, 120, 1040, 872));
    expect(
      tester.getRect(find.text('Backups')).topLeft,
      const Offset(416, 176),
    );
    expect(tester.getRect(find.text('Back up now')).top, closeTo(206, 1.2));
    expect(tester.getRect(find.text('Appearance')).top, 768);
    final key = tester.getRect(find.text('⌘N'));
    expect(key.right, closeTo(1024, 1.2));
  });

  testWidgets('Desktop title bar wordmark and ⌘P hint sit on the design grid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark().copyWith(platform: TargetPlatform.macOS),
        home: const Column(
          children: [
            DesktopTitleBar(),
            Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
    );
    await tester.pump();
    final word = tester.getRect(find.text('SYNCTER'));
    final style = tester.widget<Text>(find.text('SYNCTER')).style!;
    expect(word.left, 120);
    expect(style.letterSpacing, 1.4);
    expect(style.fontWeight, FontWeight.w400);
    final hint = tester.getRect(find.text('⌘P'));
    expect(hint.right, 1430);
    expect(hint.top, closeTo(15, 1));
  });

  testWidgets(
    'Shell job pill sits 10 px above the tab bar with an 18 px inset',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container
          .read(activityJobsProvider.notifier)
          .register(
            ActivityJob(
              id: 'backup',
              role: ToneRole.device,
              icon: 'hard-drive-upload',
              title: 'Backing up MacBook Pro',
              subtitle: '214 of 1,180 files',
              fraction: 0.18,
            ),
          );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = const FakeViewPadding(bottom: 18);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) {
              ref.read(threeTabIndexProvider).value = 1;
              return MaterialApp(
                theme: _dark(),
                home: const ThreeTabShell(
                  debugTabs: [
                    SizedBox.expand(),
                    SizedBox.expand(),
                    SizedBox.expand(),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pill = tester.getRect(find.byKey(activityPillKey));
      expect(pill.bottom, 844 - (18 + 74));
      expect(pill.top, 694);
    },
  );

  testWidgets('ToneButton loading keeps its label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: const Scaffold(
          body: ToneButton(label: 'Save', loading: true, onPressed: _noop),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('SAVE'), findsOneWidget);
  });
}

void _noop() {}
void _noopToggle(bool _) {}
