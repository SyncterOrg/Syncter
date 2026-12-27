import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_banner.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_checkbox.dart';
import 'package:syncter/src/core/widgets/tone/tone_choice_chip.dart';
import 'package:syncter/src/core/widgets/tone/tone_code_input.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_link.dart';
import 'package:syncter/src/core/widgets/tone/tone_pushed_header.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_section_header.dart';
import 'package:syncter/src/core/widgets/tone/tone_segmented.dart';
import 'package:syncter/src/core/widgets/tone/tone_select_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_sidebar.dart';
import 'package:syncter/src/core/widgets/tone/tone_skeleton.dart';
import 'package:syncter/src/core/widgets/tone/tone_steps.dart';
import 'package:syncter/src/core/widgets/tone/tone_text.dart';
import 'package:syncter/src/core/widgets/tone/tone_toggle.dart';
import 'package:syncter/src/core/widgets/tone/tone_toggle_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 900),
  double textScale = 1,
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
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('section header is uppercase heading and fires its action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await _pump(
      tester,
      ToneSectionHeader(
        'Selected backup',
        actionLabel: 'Manage',
        onAction: () => tapped++,
      ),
    );
    expect(find.text('SELECTED BACKUP'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('SELECTED BACKUP')),
      isSemantics(label: 'SELECTED BACKUP', isHeader: true),
    );
    await tester.tap(find.text('Manage'));
    expect(tapped, 1);
    semantics.dispose();
  });

  testWidgets('sidebar section draws a caption and child', (tester) async {
    await _pump(
      tester,
      const ToneSidebarSection(title: 'Activity', child: Text('rows')),
    );
    expect(find.text('ACTIVITY'), findsOneWidget);
    expect(find.text('rows'), findsOneWidget);
  });

  testWidgets('ToneLink exposes button semantics and disabled state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await _pump(
      tester,
      Column(
        children: [
          ToneLink(label: 'Open', onTap: () => tapped++),
          const ToneLink(label: 'Off', onTap: null),
        ],
      ),
    );
    final open = tester.getSemantics(find.bySemanticsLabel('Open'));
    expect(open.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.tap(find.text('Open'));
    expect(tapped, 1);
    final off = tester.getSemantics(find.bySemanticsLabel('Off'));
    expect(off.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('ToneGroupCard draws inset hairlines and ToneCard taps', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await _pump(
      tester,
      Column(
        children: [
          ToneGroupCard(children: const [Text('one'), Text('two')]),
          ToneCard(
            onTap: () => tapped++,
            semanticLabel: 'Open card',
            child: const Text('card body'),
          ),
        ],
      ),
    );
    final divider = tester.widget<Divider>(find.byType(Divider));
    expect(divider.thickness, 1);
    expect(find.byType(Padding), findsWidgets);
    await tester.tap(find.text('card body'));
    expect(tapped, 1);
    expect(find.bySemanticsLabel('Open card'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('ToneListRow taps, shows progress and value rows', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await _pump(
      tester,
      Column(
        children: [
          ToneListRow(
            title: 'Version 1',
            subtitle: 'Today',
            onTap: () => tapped++,
            progress: 0.5,
          ),
          const ToneListRow(title: 'Read only', value: '100'),
          const ToneValueRow(label: 'Keep daily', value: '7'),
          const ToneChoiceRow(
            title: 'Manual',
            description: 'When you tap',
            selected: true,
          ),
        ],
      ),
    );
    await tester.tap(find.text('Version 1'));
    expect(tapped, 1);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('Keep daily'), findsOneWidget);
    final choice = tester.getSemantics(
      find.bySemanticsLabel('Manual. When you tap'),
    );
    expect(choice, isSemantics(isSelected: true));
    semantics.dispose();
  });

  testWidgets('toggle row toggles by row tap and respects disabled', (
    tester,
  ) async {
    var value = false;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Column(
          children: [
            ToneToggleRow(
              title: 'Clean up',
              subtitle: 'Weekly',
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
            ToneToggleRow(
              title: 'Locked',
              value: false,
              enabled: false,
              onChanged: (_) {},
            ),
            ToneToggle(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Clean up'));
    await tester.pump();
    expect(value, isTrue);
    expect(
      tester.widget<ToneToggle>(find.byType(ToneToggle).first).value,
      isTrue,
    );
    await tester.tap(find.text('Locked'));
    await tester.pump();
    expect(find.text('Locked'), findsOneWidget);
  });

  testWidgets('checkbox and checkbox row toggle and keep their key', (
    tester,
  ) async {
    var checked = false;
    const key = ValueKey('check.me');
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => ToneCheckboxRow(
          value: checked,
          label: 'I saved it',
          subtitle: 'Store it safely.',
          checkboxKey: key,
          onChanged: (next) => setState(() => checked = next),
        ),
      ),
    );
    expect(tester.widget<ToneCheckbox>(find.byKey(key)).value, isFalse);
    await tester.tap(find.byKey(key));
    await tester.pump();
    expect(tester.widget<ToneCheckbox>(find.byKey(key)).value, isTrue);
    expect(find.text('I saved it'), findsOneWidget);
  });

  testWidgets('choice chip is intrinsic width and exposes selected state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: ToneChoiceChip(
          label: 'Copy',
          icon: 'copy',
          selected: true,
          onTap: () => tapped++,
        ),
      ),
    );
    final size = tester.getSize(find.byType(ToneChoiceChip));
    expect(size.width, lessThan(160));
    expect(size.height, 32);
    final node = tester.getSemantics(find.bySemanticsLabel('Copy'));
    expect(node, isSemantics(isSelected: true, hasTapAction: true));
    await tester.tap(find.text('Copy'));
    expect(tapped, 1);
    semantics.dispose();
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'the segmented marker ${reduced ? 'jumps with reduced motion' : 'slides'}',
      (tester) async {
        var layout = 'mosaic';
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: ToneSegmented<String>(
                options: const [
                  ToneSelectOption(value: 'mosaic', label: 'Mosaic'),
                  ToneSelectOption(value: 'list', label: 'List'),
                  ToneSelectOption(value: 'gallery', label: 'Gallery'),
                ],
                selected: layout,
                onSelected: (value) => setState(() => layout = value),
              ),
            ),
          ),
        );
        double marker() => tester
            .getCenter(
              find.descendant(
                of: find.byType(FractionallySizedBox),
                matching: find.byType(Container),
              ),
            )
            .dx;
        double cell(String label) => tester.getCenter(find.text(label)).dx;

        expect(marker(), closeTo(cell('Mosaic'), 0.5));
        await tester.tap(find.text('Gallery'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(
          marker(),
          reduced
              ? closeTo(cell('Gallery'), 0.5)
              : inExclusiveRange(cell('Mosaic'), cell('Gallery')),
        );
        await tester.pumpAndSettle();
        expect(marker(), closeTo(cell('Gallery'), 0.5));
      },
    );
  }

  testWidgets('segmented control and select field change value', (
    tester,
  ) async {
    var layout = 'mosaic';
    String? provider;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Column(
          children: [
            ToneSegmented<String>(
              options: const [
                ToneSelectOption(value: 'mosaic', label: 'Mosaic'),
                ToneSelectOption(value: 'list', label: 'List'),
              ],
              selected: layout,
              onSelected: (value) => setState(() => layout = value),
            ),
            ToneSelectField<String>(
              label: 'S3 provider',
              value: provider,
              options: const [
                ToneSelectOption(value: 'AWS', label: 'Amazon S3'),
                ToneSelectOption(value: 'Other', label: 'Other compatible'),
              ],
              onChanged: (value) => setState(() => provider = value),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('List'));
    await tester.pump();
    expect(layout, 'list');

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other compatible').last);
    await tester.pumpAndSettle();
    expect(provider, 'Other');
  });

  testWidgets('text field, code input and skeleton render their parts', (
    tester,
  ) async {
    final controller = TextEditingController();
    final code = TextEditingController();
    final semantics = tester.ensureSemantics();
    addTearDown(controller.dispose);
    addTearDown(code.dispose);
    var codeChanged = '';
    await _pump(
      tester,
      Column(
        children: [
          ToneField(
            controller: controller,
            label: 'Name',
            hint: 'Documents mirror',
            note: 'Shown in lists.',
            prefixGlyph: 'folder',
            trailing: const Icon(Icons.clear, size: 14),
          ),
          ToneCodeInput(
            controller: code,
            length: 6,
            onChanged: (value) => codeChanged = value,
          ),
          const ToneSkeleton(rows: 2, semanticsLabel: 'Loading versions'),
          const ToneStepDots(count: 3, active: 1),
          const ToneSteps(count: 3, active: 2),
          const ToneErrorNote('Could not save'),
          const ToneNote('Note line'),
        ],
      ),
    );
    expect(find.text('Name'), findsOneWidget);
    expect(find.text('Shown in lists.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Docs');
    expect(controller.text, 'Docs');

    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump();
    expect(codeChanged, '123456');
    expect(find.text('1'), findsOneWidget);
    expect(find.bySemanticsLabel('Loading versions'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 2 of 3'), findsOneWidget);
    expect(find.text('Could not save'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('pushed header and icon button expose actions', (tester) async {
    final semantics = tester.ensureSemantics();
    var backs = 0;
    var pressed = 0;
    await _pump(
      tester,
      Column(
        children: [
          TonePushedHeader(
            title: 'Sync activity',
            subtitle: 'Recent jobs',
            onBack: () => backs++,
            trailing: ToneIconButton(
              icon: 'refresh-ccw',
              tooltip: 'Refresh',
              onPressed: () => pressed++,
            ),
          ),
        ],
      ),
    );
    expect(find.text('Sync activity'), findsOneWidget);
    expect(find.text('Recent jobs'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    expect(backs, 1);
    await tester.tap(find.byTooltip('Refresh'));
    expect(pressed, 1);
    semantics.dispose();
  });

  testWidgets('shared controls fit 320 px at 1.3x text scale', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      ToneListRow(
        title: 'A long backup location name that should truncate',
        subtitle: 'This device · /very/long/path/for/testing/overflow',
        trailing: const ToneToggle(value: true, visualOnly: true),
        onTap: () {},
      ),
      size: const Size(320, 640),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    await _pump(
      tester,
      ToneField(
        controller: controller,
        label: 'Backup folder',
        hint: 'Choose a folder',
        trailing: const SizedBox(width: 40),
      ),
      size: const Size(320, 640),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    await _pump(
      tester,
      ToneSelectField<String>(
        label: 'Destination connection',
        value: 'Cloudflare R2',
        options: const [
          ToneSelectOption(value: 'Cloudflare R2', label: 'Cloudflare R2'),
        ],
        onChanged: (_) {},
      ),
      size: const Size(320, 640),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ToneGroupCard hairlines do not add height and ToneCard has no inset',
    (tester) async {
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: ToneGroupCard(
            children: const [
              SizedBox(
                height: 56,
                child: Align(alignment: Alignment.topLeft, child: Text('one')),
              ),
              SizedBox(
                height: 56,
                child: Align(alignment: Alignment.topLeft, child: Text('two')),
              ),
            ],
          ),
        ),
      );
      expect(tester.getSize(find.byType(ToneGroupCard)).height, 112);
      final card = tester.getRect(find.byType(ToneCard).first);
      final one = tester.getRect(find.text('one'));
      expect(one.left, card.left);
      final two = tester.getRect(find.text('two'));
      expect(two.top - one.top, 56);
    },
  );

  testWidgets(
    'ToneListRow matches the design leading offsets and fixed heights',
    (tester) async {
      await _pump(
        tester,
        SizedBox(
          width: 520,
          child: ToneGroupCard(
            children: [
              ToneListRow(
                title: 'Edit pair',
                leading: const ToneRowGlyph('pencil'),
                height: 56,
                showChevron: true,
                onTap: () {},
              ),
              ToneListRow(
                title: 'Delete pair',
                leading: const ToneRowGlyph('trash', danger: true),
                height: 56,
                showChevron: false,
                onTap: () {},
              ),
              ToneListRow(
                title: 'Schedule',
                subtitle: 'Daily at 13:00',
                leading: const ToneTile(
                  role: ToneRole.amber,
                  icon: 'calendar',
                  size: 40,
                ),
                showChevron: true,
              ),
            ],
          ),
        ),
      );
      final card = tester.getRect(find.byType(ToneCard).first);
      final edit = tester.getRect(find.text('Edit pair'));
      final delete = tester.getRect(find.text('Delete pair'));
      final schedule = tester.getRect(find.text('Schedule'));
      expect(edit.left - card.left, 56);
      expect(delete.left - card.left, 56);
      expect(delete.top - edit.top, 56);
      expect(schedule.left - card.left, 68);
      final row = tester.getRect(find.byType(ToneListRow).first);
      expect(row.height, 56);
    },
  );

  testWidgets('section captions and button labels use the design typography', (
    tester,
  ) async {
    await _pump(
      tester,
      Column(
        children: [
          ToneSectionHeader(
            'Recent runs',
            actionLabel: 'See all',
            onAction: () {},
          ),
          ToneButton(label: 'Run now', onPressed: () {}),
        ],
      ),
    );
    final caption = tester.widget<Text>(find.text('RECENT RUNS'));
    expect(caption.style?.fontSize, 10);
    expect(caption.style?.fontWeight, FontWeight.w400);
    expect(caption.style?.letterSpacing, 1.4);
    final action = tester.widget<Text>(find.text('See all'));
    expect(action.style?.fontSize, 12.5);
    expect(action.style?.fontWeight, FontWeight.w400);
    final button = tester.widget<Text>(find.text('RUN NOW'));
    expect(button.style?.fontSize, 11.5);
    expect(button.style?.fontWeight, FontWeight.w400);
    expect(button.style?.letterSpacing, 1.4);
  });

  testWidgets('ToneLink muted uses 500 and accent uses 600', (tester) async {
    final accent = ToneRole.device.accent(Brightness.dark);
    await _pump(
      tester,
      Column(
        children: [
          ToneLink(label: 'Muted link', onTap: () {}),
          ToneLink(label: 'Accent link', color: accent, onTap: () {}),
        ],
      ),
    );
    expect(
      tester.widget<Text>(find.text('Muted link')).style?.fontWeight,
      FontWeight.w500,
    );
    expect(
      tester.widget<Text>(find.text('Accent link')).style?.fontWeight,
      FontWeight.w600,
    );
  });

  testWidgets('ToneBanner action button keeps its 88 px minimum width', (
    tester,
  ) async {
    await _pump(
      tester,
      ToneBanner(
        role: ToneRole.amber,
        title: 'Reconnect Cloud Account',
        actionLabel: 'Retry',
        onAction: () {},
      ),
      size: const Size(390, 400),
    );
    expect(tester.getSize(find.byType(ToneButton)).width, 88);
  });

  testWidgets(
    'ToneBanner long action widens past 88 px without clipping at 320 px',
    (tester) async {
      await _pump(
        tester,
        ToneBanner(
          role: ToneRole.amber,
          title: 'Choose a backup first',
          body: 'Choose where this backup should go.',
          actionLabel: 'Choose a backup',
          onAction: () {},
        ),
        size: const Size(320, 500),
        textScale: 1.3,
      );
      final button = find.byType(ToneButton);
      expect(tester.getSize(button).width, greaterThan(88));
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text('CHOOSE A BACKUP'),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('busy form fields keep their normal, undimmed look', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      Column(
        children: [
          ToneField(controller: controller, label: 'Email', enabled: false),
          const SizedBox(height: 12),
          const ToneSelectField<String>(
            label: 'Role',
            value: 'Read',
            options: [ToneSelectOption(value: 'Read', label: 'Read')],
            onChanged: null,
          ),
          const SizedBox(height: 12),
          const ToneToggleRow(
            title: 'Dry run',
            value: false,
            enabled: false,
            onChanged: _noopToggle,
          ),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Opacity), findsNothing);
  });
}

void _noopToggle(bool value) {}
