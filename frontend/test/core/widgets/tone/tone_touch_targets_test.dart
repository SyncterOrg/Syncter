import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_checkbox.dart';
import 'package:syncter/src/core/widgets/tone/tone_choice_chip.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_link.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_segmented.dart';
import 'package:syncter/src/core/widgets/tone/tone_select_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_tap_target.dart';

import '../../../support/text_fit.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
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
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: appChild!,
      ),
      home: Scaffold(
        body: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  testWidgets('ToneIconButton keeps its 32 px visual with a 44 px tap area', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      ToneIconButton(
        icon: 'refresh-cw',
        tooltip: 'Refresh',
        onPressed: () => taps++,
      ),
    );
    final rect = tester.getRect(find.byType(ToneIconButton));
    expect(rect.size, const Size(32, 32));
    final center = rect.center;
    // A point 21 px right of the center is outside the 32 px visual but inside
    // the 44 px target.
    await tester.tapAt(center + const Offset(21, 0));
    await tester.pump();
    expect(taps, 1);
    await tester.tapAt(center + const Offset(0, 21));
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('ToneTapTarget caps expansion on a side near a neighbour', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      Padding(
        padding: const EdgeInsets.all(24),
        child: ToneTapTarget(
          minSize: 44,
          layoutWidth: 30,
          layoutHeight: 30,
          maxExtendRight: 2,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox(width: 44, height: 44),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(ToneTapTarget));
    expect(rect.size, const Size(30, 30));
    // The left side keeps its full 7 px expansion.
    await tester.tapAt(rect.center - const Offset(21, 0));
    await tester.pump();
    expect(taps, 1);
    // The right side stops 2 px past the drawn box.
    await tester.tapAt(rect.center + const Offset(16, 0));
    await tester.pump();
    expect(taps, 2);
    await tester.tapAt(rect.center + const Offset(18, 0));
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('ToneChoiceChip keeps 32 px height and taps in the 44 px row', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      ToneChoiceChip(label: 'Copy', selected: true, onTap: () => taps++),
    );
    final rect = tester.getRect(find.byType(ToneChoiceChip));
    expect(rect.height, 32);
    await tester.tapAt(rect.center + const Offset(0, 21));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('ToneSegmented and ToneCheckbox expand their tap targets', (
    tester,
  ) async {
    var layout = 'mosaic';
    var checked = false;
    await _pump(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToneSegmented<String>(
            options: const [
              ToneSelectOption(value: 'mosaic', label: 'Mosaic'),
              ToneSelectOption(value: 'list', label: 'List'),
            ],
            selected: layout,
            onSelected: (value) => layout = value,
          ),
          ToneCheckbox(
            value: checked,
            semanticLabel: 'Agree',
            onChanged: (value) => checked = value,
          ),
        ],
      ),
    );
    final segmented = tester.getRect(find.byType(ToneSegmented<String>));
    expect(segmented.height, 36);
    await tester.tapAt(Offset(50, segmented.center.dy + 21));
    await tester.pump();
    expect(layout, 'mosaic'); // tapped inside the first half; still selects it
    await tester.tapAt(Offset(300, segmented.center.dy + 21));
    await tester.pump();
    expect(layout, 'list');

    final checkbox = tester.getRect(find.byType(ToneCheckbox));
    expect(checkbox.size, const Size(22, 22));
    await tester.tapAt(checkbox.center + const Offset(0, 21));
    await tester.pump();
    expect(checked, isTrue);
  });

  testWidgets(
    'busy button keeps its label clear of the loader and ignores taps',
    (tester) async {
      var taps = 0;
      await _pump(
        tester,
        Padding(
          padding: const EdgeInsets.all(24),
          child: ToneButton(
            label: 'Recover into a new subfolder',
            icon: 'rotate-ccw',
            expand: true,
            loading: true,
            onPressed: () => taps++,
          ),
        ),
        size: const Size(320, 844),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      final label = tester.getRect(find.text('RECOVER INTO A NEW SUBFOLDER'));
      final loader = tester.getRect(find.byType(ToneLoader));
      expect(label.overlaps(loader), isFalse);
      final paragraph = tester.renderObject<RenderParagraph>(
        find
            .descendant(
              of: find.text('RECOVER INTO A NEW SUBFOLDER'),
              matching: find.byType(RichText),
            )
            .first,
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      await tester.tap(find.byType(ToneButton));
      await tester.tap(find.byType(ToneButton));
      await tester.pump();
      expect(taps, 0);
    },
  );

  testWidgets('ToneLink wraps to two lines and keeps a 44 px target', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      SizedBox(
        width: 120,
        child: ToneLink(
          label: 'Sign in or create an account',
          centered: true,
          onTap: () => taps++,
        ),
      ),
    );
    final link = tester.getRect(find.byType(ToneLink));
    expect(link.height, greaterThanOrEqualTo(44));
    await tester.tapAt(link.center + const Offset(0, 10));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('single-line link taps in its invisible 44 px target', (
    tester,
  ) async {
    var taps = 0;
    await _pump(tester, ToneLink(label: 'Open', onTap: () => taps++));
    final link = tester.getRect(find.byType(ToneLink));
    expect(link.height, lessThan(44));
    await tester.tapAt(link.center + const Offset(0, 21));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('a disabled busy field tells the screen reader it is read-only', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      ToneField(controller: controller, label: 'Name', enabled: false),
    );
    final data = tester
        .getSemantics(find.byType(EditableText))
        .getSemanticsData();
    expect(data.flagsCollection.isReadOnly, isTrue);
    expect(data.flagsCollection.isEnabled.toBoolOrNull(), isFalse);
    semantics.dispose();
  });
}
