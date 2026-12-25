import 'dart:async';

import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/command_palette.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_checkbox.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_select_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_sync_stopped_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/tone/tone_toggle_row.dart';

import '../../../support/text_fit.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool accessibleNavigation = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          accessibleNavigation: accessibleNavigation,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: Padding(padding: const EdgeInsets.all(24), child: child),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

/// The surface the ink of [target] is painted on.
Finder _inkSurface(Finder target) =>
    find.ancestor(of: target, matching: find.byType(Material)).first;

void main() {
  setUpAll(loadToneTestFonts);

  group('a screen reader', () {
    testWidgets('hears the label as the name of a field, once', (tester) async {
      final password = TextEditingController();
      final repeat = TextEditingController();
      addTearDown(password.dispose);
      addTearDown(repeat.dispose);
      await _pump(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToneField(
              label: 'Password',
              controller: password,
              obscureText: true,
              onTrailingTap: () {},
            ),
            ToneField(
              label: 'Repeat password',
              controller: repeat,
              hint: 'Type it again',
              validator: (_) => null,
            ),
            ToneSelectField<String>(
              label: 'Storage',
              value: 'device',
              options: const [
                ToneSelectOption(value: 'device', label: 'This device'),
              ],
              onChanged: (_) {},
            ),
          ],
        ),
      );

      for (final (index, name) in ['Password', 'Repeat password'].indexed) {
        final node = tester.getSemantics(find.byType(EditableText).at(index));
        final data = node.getSemanticsData();
        expect(data.flagsCollection.isTextField, isTrue, reason: name);
        expect(data.label, startsWith(name));
        expect(
          find.semantics.byPredicate((node) => node.label.contains(name)),
          findsOne,
        );
      }
      // The eye button keeps its own name.
      expect(
        find.semantics.byPredicate((node) => node.tooltip == 'Show password'),
        findsOne,
      );
      expect(
        tester.getSemantics(find.text('This device')).label,
        allOf(contains('Storage'), contains('This device')),
      );
    });

    testWidgets('hears the second line of a row', (tester) async {
      await _pump(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToneToggleRow(
              title: 'Start at login',
              subtitle: 'Without a window.',
              value: true,
              onChanged: (_) {},
            ),
            ToneCheckboxRow(
              value: false,
              label: 'Delete the files too',
              subtitle: 'This cannot be undone.',
              onChanged: (_) {},
            ),
          ],
        ),
      );
      expect(
        find.bySemanticsLabel('Start at login. Without a window.'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Delete the files too. This cannot be undone.'),
        findsOneWidget,
      );
    });

    testWidgets('is told which command the arrow keys reached', (tester) async {
      final spoken = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final event = message! as Map;
          if (event['type'] == 'announce') {
            spoken.add((event['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(supportsAnnounce: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await _pump(
        tester,
        CommandPalette(
          commands: [
            for (final name in ['Back up now', 'Open files'])
              PaletteCommand(
                id: name,
                label: name,
                category: 'Go to',
                glyph: 'search',
                onInvoke: () {},
              ),
          ],
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 200));
      expect(spoken, ['Open files']);
      expect(
        tester
            .getSemantics(find.text('Open files'))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
    });

    testWidgets('has time for Undo, and can close the toast', (tester) async {
      await _pump(tester, const Text('host'), accessibleNavigation: true);
      var commits = 0;
      unawaited(
        showUndoToast(
          tester.element(find.text('host')),
          message: 'Versions deleted',
          onCommit: () => commits++,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('UNDO'), findsOneWidget);
      expect(commits, 0);

      await tester.tap(find.bySemanticsLabel('Close'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(commits, 1);
      expect(find.text('Versions deleted'), findsNothing);
    });
  });

  group('the keyboard', () {
    testWidgets('reaches a checkbox', (tester) async {
      var value = false;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => ToneCheckbox(
            value: value,
            semanticLabel: 'photo.jpg',
            onChanged: (next) => setState(() => value = next),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(value, isTrue);
    });

    testWidgets('shows where it is in cards and sheets', (tester) async {
      await _pump(tester, ToneCard(onTap: () {}, child: const Text('card')));
      expect(
        find.descendant(
          of: find.byType(ToneCard),
          matching: _inkSurface(find.byType(InkWell)),
        ),
        findsOneWidget,
      );

      for (final (size, key) in [
        (const Size(390, 844), toneSheetKey),
        (const Size(1440, 900), toneSidePanelKey),
      ]) {
        await _pump(tester, const Text('host'), size: size);
        unawaited(
          showToneSheet<void>(
            tester.element(find.text('host')),
            title: 'Choose',
            builder: (_) => ToneListRow(title: 'row', onTap: () {}),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.descendant(
            of: find.byKey(key),
            matching: _inkSurface(
              find.ancestor(
                of: find.text('row'),
                matching: find.byType(InkWell),
              ),
            ),
          ),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.text('row'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }
    });

    testWidgets('stays in the tab on screen, and hidden tabs stand still', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final reached = <String>{};
      Widget tab(String name) => Builder(
        builder: (context) => Column(
          children: [
            Text('$name ${TickerMode.valuesOf(context).enabled}'),
            Focus(
              onFocusChange: (focused) {
                if (focused) reached.add(name);
              },
              child: const SizedBox(width: 10, height: 10),
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              ref.read(threeTabIndexProvider).value = 1;
              return MaterialApp(
                home: ThreeTabShell(
                  debugTabs: [tab('files'), tab('backup'), tab('settings')],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(reached, {'backup'});
      expect(find.text('backup true'), findsOneWidget);
      expect(find.text('files false', skipOffstage: false), findsOneWidget);
      expect(find.text('settings false', skipOffstage: false), findsOneWidget);
      // The rail draws its focus above its own colour.
      final rail = find.ancestor(
        of: find.byTooltip('Files'),
        matching: find.byType(SafeArea),
      );
      expect(
        find.descendant(
          of: find.ancestor(of: rail.first, matching: find.byType(Container)),
          matching: _inkSurface(rail.first),
        ),
        findsWidgets,
      );
    });
  });

  group('large text', () {
    testWidgets('makes a short button taller instead of cutting it', (
      tester,
    ) async {
      const label = 'Choose the folder again and go on';
      await _pump(
        tester,
        const ToneButton(
          label: label,
          compact: true,
          height: 32,
          expand: true,
          icon: 'folder',
          onPressed: _nothing,
        ),
        size: const Size(248, 600),
        textScale: 1.3,
      );
      final text = find.text(label.toUpperCase());
      expect(tester.takeException(), isNull);
      expect(tester.getSize(text).height, greaterThan(32));
      expect(
        tester.getSize(find.byType(ToneButton)).height,
        greaterThanOrEqualTo(tester.getSize(text).height),
      );
    });

    testWidgets('does not push a button out of its row', (tester) async {
      for (final loading in [false, true]) {
        await _pump(
          tester,
          ToneButton(
            label: 'Choose the folder again and go on',
            loading: loading,
            onPressed: _nothing,
          ),
          size: const Size(248, 600),
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull, reason: 'loading: $loading');
      }
    });

    testWidgets('a button keeps its drawn height at normal size', (
      tester,
    ) async {
      for (final height in [32.0, 36.0, 40.0, 44.0]) {
        await _pump(
          tester,
          ToneButton(
            label: 'Retry',
            kind: ToneButtonKind.secondary,
            height: height,
            onPressed: _nothing,
          ),
        );
        expect(tester.getSize(find.byType(ToneButton)).height, height);
      }
    });

    testWidgets('moves the lines of the stopped card apart', (tester) async {
      const title = "Syncter can't read “Holiday photos”";
      Widget card() => ToneSyncStoppedCard(
        title: title,
        primaryLabel: 'Choose the folder again',
        onPrimary: _nothing,
        onTryAgain: _nothing,
      );

      // The drawn sizes.
      await _pump(tester, card());
      expect(tester.getSize(find.byType(ToneSyncStoppedCard)).height, 214);
      await _pump(tester, card(), size: const Size(568, 600));
      expect(tester.getSize(find.byType(ToneSyncStoppedCard)).height, 156);

      for (final width in [320.0, 390.0, 568.0]) {
        await _pump(tester, card(), size: Size(width, 700), textScale: 1.3);
        expect(tester.takeException(), isNull);
        expect(
          tester
              .renderObject<RenderParagraph>(find.text(title))
              .didExceedMaxLines,
          isFalse,
        );
        final body = tester.getRect(find.text('Nothing was changed.'));
        expect(
          tester.getRect(find.text(title)).bottom,
          lessThanOrEqualTo(body.top),
        );
        expect(
          body.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(ToneButton).first).top),
        );
      }
    });
  });
}

void _nothing() {}
