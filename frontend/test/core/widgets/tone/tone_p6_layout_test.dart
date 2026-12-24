import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/utils/transfer_formatters.dart';
import 'package:syncter/src/core/widgets/tone/tone_banner.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_choice_chip.dart';
import 'package:syncter/src/core/widgets/tone/tone_glow_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon_button.dart';
import 'package:syncter/src/core/widgets/tone/halftone_painter.dart';
import 'package:syncter/src/core/widgets/tone/tone_illustration.dart';
import 'package:syncter/src/core/widgets/tone/tone_link.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_pushed_header.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_section_header.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

import '../../../support/text_fit.dart';

ThemeData _dark() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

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
      theme: _dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void _noop() {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  testWidgets('ToneGlowCard border does not inset its child or add height', (
    tester,
  ) async {
    await _pump(
      tester,
      SizedBox(
        width: 342,
        height: 196,
        child: ToneGlowCard(
          role: ToneRole.cloud,
          padding: EdgeInsets.zero,
          child: Container(key: const ValueKey('glow.child')),
        ),
      ),
    );
    final card = tester.getRect(find.byType(ToneGlowCard));
    final child = tester.getRect(find.byKey(const ValueKey('glow.child')));
    expect(card.height, 196);
    expect(child, card);
  });

  testWidgets('ToneButton draws the design heights', (tester) async {
    await _pump(
      tester,
      Column(
        children: [
          const ToneButton(label: 'Default', onPressed: _noop),
          const ToneButton(label: 'Compact', compact: true, onPressed: _noop),
          const ToneButton(
            label: 'Quiet',
            kind: ToneButtonKind.quiet,
            onPressed: _noop,
          ),
          const ToneButton(label: 'H36', height: 36, onPressed: _noop),
          const ToneButton(label: 'H44', height: 44, onPressed: _noop),
          const ToneButton(label: 'H48', height: 48, onPressed: _noop),
        ],
      ),
    );
    final buttons = find.byType(ToneButton);
    expect(tester.getSize(buttons.at(0)).height, 50);
    expect(tester.getSize(buttons.at(1)).height, 40);
    expect(tester.getSize(buttons.at(2)).height, 44);
    expect(tester.getSize(buttons.at(3)).height, 36);
    expect(tester.getSize(buttons.at(4)).height, 44);
    expect(tester.getSize(buttons.at(5)).height, 48);
  });

  testWidgets('ToneSectionHeader action row is 20 px and caption top aligned', (
    tester,
  ) async {
    await _pump(
      tester,
      const SizedBox(
        width: 342,
        child: ToneSectionHeader(
          'Your backups',
          actionLabel: '+ New',
          onAction: _noop,
        ),
      ),
      size: const Size(390, 100),
    );
    final row = tester.getRect(find.byType(ToneSectionHeader));
    final caption = tester.getRect(find.text('YOUR BACKUPS'));
    final action = tester.getRect(find.text('+ New'));
    expect(row.height, 20);
    expect(caption.top - row.top, 0);
    expect(action.top - row.top, -2);
    expect(action.right, row.right);
  });

  testWidgets('Type tokens use the design sizes', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => Column(
          children: [
            Text('Card title', style: context.toneCardTitle),
            const TonePushedHeader(
              title: 'Version history',
              subtitle: 'MacBook Pro',
            ),
          ],
        ),
      ),
      size: const Size(1440, 900),
    );
    final card = tester.widget<Text>(find.text('Card title')).style!;
    expect(card.fontSize, 22);
    expect(card.height, closeTo(27 / 22, 0.001));
    expect(card.fontWeight, FontWeight.w600);
    final title = tester.widget<Text>(find.text('Version history')).style!;
    expect(title.fontSize, 30);
    expect(title.fontWeight, FontWeight.w700);
    expect(title.height, closeTo(36 / 30, 0.001));
    expect(title.letterSpacing, -1.0);
    final titleRect = tester.getRect(find.text('Version history'));
    final subRect = tester.getRect(find.text('MacBook Pro'));
    expect(subRect.top - titleRect.top, 46);
  });

  testWidgets('TonePushedHeader wide Files-stack title is 32/700 with 46 gap', (
    tester,
  ) async {
    await _pump(
      tester,
      const SizedBox(
        width: 1200,
        child: TonePushedHeader(
          title: 'Shares',
          subtitle: 'Encrypted files shared by or with you.',
          wideTitleSize: 32,
        ),
      ),
      size: const Size(1440, 300),
    );
    final title = tester.widget<Text>(find.text('Shares')).style!;
    expect(title.fontSize, 32);
    expect(title.fontWeight, FontWeight.w700);
    final titleRect = tester.getRect(find.text('Shares'));
    final subRect = tester.getRect(
      find.text('Encrypted files shared by or with you.'),
    );
    expect(subRect.top - titleRect.top, 46);
  });

  testWidgets('ToneLink header action sits at the wide design offset', (
    tester,
  ) async {
    await _pump(
      tester,
      const SizedBox(
        width: 1200,
        child: TonePushedHeader(
          title: 'Manage versions',
          trailing: ToneLink(
            label: 'Delete 2',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      size: const Size(1440, 300),
    );
    final title = tester.getRect(find.text('Manage versions'));
    final link = tester.getRect(find.text('Delete 2'));
    expect(link.top - title.top, closeTo(10, 0.6));
  });

  testWidgets('ToneListRow progress rows are 64 px with the design bar width', (
    tester,
  ) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneListRow(
            title: 'iPhone',
            subtitle: 'This device · backing up',
            leading: const ToneTile(
              role: ToneRole.device,
              icon: 'smartphone',
              size: 40,
            ),
            progress: 0.18,
            trailingGap: 12,
            trailing: const SizedBox(
              width: 44,
              child: Text('18%', textAlign: TextAlign.right),
            ),
          ),
        ),
      ),
    );
    final row = tester.getRect(find.byType(ToneListRow));
    final title = tester.getRect(find.text('iPhone'));
    final bar = tester.getRect(find.byType(ToneProgressBar));
    expect(row.height, 64);
    expect(title.left - row.left, 68);
    expect(title.top - row.top, 13);
    expect(bar.left - row.left, 68);
    expect(bar.width, 202);
    expect(bar.top - row.top, 55);
    expect(bar.height, 4);
  });

  testWidgets('ToneListRow keeps a wrapped row title at the design offset', (
    tester,
  ) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneListRow(
            title: 'Cloud Recovery',
            subtitle: 'Optional provider-assisted recovery that wraps onto a second line.',
            leading: const ToneRowGlyph('shield-check'),
          ),
        ),
      ),
    );
    final row = tester.getRect(find.byType(ToneListRow));
    final title = tester.getRect(find.text('Cloud Recovery'));
    expect(title.top - row.top, 13);
    expect(row.height, 73);
  });

  testWidgets('ToneListRow uses the desktop 310 px progress bar', (
    tester,
  ) async {
    await _pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 520,
          child: ToneListRow(
            title: 'MacBook Pro',
            subtitle: 'This device · backing up',
            leading: const ToneTile(
              role: ToneRole.device,
              icon: 'laptop',
              size: 40,
            ),
            progress: 0.18,
            progressWidth: 310,
            trailingGap: 12,
            trailing: const SizedBox(
              width: 44,
              child: Text('18%', textAlign: TextAlign.right),
            ),
          ),
        ),
      ),
      size: const Size(1440, 900),
    );
    final row = tester.getRect(find.byType(ToneListRow));
    final bar = tester.getRect(find.byType(ToneProgressBar));
    expect(row.height, 64);
    expect(bar.left - row.left, 68);
    expect(bar.width, 310);
    expect(bar.top - row.top, 55);
  });

  testWidgets('ToneChoiceRow uses the 56 px row and 15/600 title', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneChoiceRow(
            title: 'Scheduled',
            description: 'Run on a schedule',
            selected: true,
          ),
        ),
      ),
    );
    final row = tester.getRect(find.byType(ToneChoiceRow));
    final titleRect = tester.getRect(find.text('Scheduled'));
    final descRect = tester.getRect(find.text('Run on a schedule'));
    final title = tester.widget<Text>(find.text('Scheduled')).style!;
    expect(row.height, 56);
    expect(title.fontSize, 15);
    expect(title.fontWeight, FontWeight.w600);
    expect(titleRect.top - row.top, 12);
    expect(descRect.top - row.top, 33);
  });

  testWidgets('ToneEmptyState phone reserves two body lines and 48 px button', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 342,
          child: ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No backups yet',
            body: 'Create your first backup to protect your files.',
            actionLabel: 'New backup',
            actionIcon: 'plus',
            onAction: _noop,
          ),
        ),
      ),
      size: const Size(390, 844),
    );
    final title = tester.getRect(find.text('No backups yet'));
    final button = tester.getRect(find.byType(ToneButton));
    expect(button.top - title.top, closeTo(92, 0.6));
    expect(button.height, 48);
    expect(button.width, 220);
    expect(
      tester.widget<Text>(find.text('No backups yet')).style?.fontSize,
      20,
    );
  });

  testWidgets('ToneEmptyState desktop uses 320 art and 24/14 typography', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 760,
          child: ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No backups yet',
            body: 'Create your first backup to protect your files.',
            actionLabel: 'New backup',
            actionIcon: 'plus',
            onAction: _noop,
            maxArtWidth: 320,
          ),
        ),
      ),
      size: const Size(1440, 900),
    );
    final art = tester.getRect(find.byType(ToneIllustration));
    final titleRect = tester.getRect(find.text('No backups yet'));
    final title = tester.widget<Text>(find.text('No backups yet')).style!;
    final body = tester
        .widget<Text>(
          find.text('Create your first backup to protect your files.'),
        )
        .style!;
    final button = tester.getRect(find.byType(ToneButton));
    expect(art.width, 320);
    expect(title.fontSize, 24);
    expect(title.fontWeight, FontWeight.w600);
    expect(body.fontSize, 14);
    expect(button.width, 240);
    expect(button.height, 48);
    expect(button.top - titleRect.top, closeTo(89, 0.6));
  });

  testWidgets('ToneEmptyState in a Backup-stack desktop column keeps the '
      'phone empty layout', (tester) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 760,
          child: ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No backups yet',
            body: 'Create your first backup to protect your files.',
            actionLabel: 'New backup',
            actionIcon: 'plus',
            onAction: _noop,
          ),
        ),
      ),
      size: const Size(1440, 900),
    );
    final art = tester.getRect(find.byType(ToneIllustration));
    final titleRect = tester.getRect(find.text('No backups yet'));
    final title = tester.widget<Text>(find.text('No backups yet')).style!;
    final body = tester
        .widget<Text>(
          find.text('Create your first backup to protect your files.'),
        )
        .style!;
    final button = tester.getRect(find.byType(ToneButton));
    expect(art.width, 220);
    expect(title.fontSize, 20);
    expect(title.fontWeight, FontWeight.w600);
    expect(body.fontSize, 13.5);
    expect(button.width, 220);
    expect(button.height, 48);
    expect(titleRect.top - art.top, 181);
    expect(button.top - titleRect.top, closeTo(72, 0.6));
  });

  testWidgets(
    'ToneChoiceChip has the design intrinsic width and 32 px height',
    (tester) async {
      await _pump(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: ToneChoiceChip(label: 'Copy', icon: 'copy', selected: true),
        ),
      );
      final chip = tester.getRect(find.byType(ToneChoiceChip));
      expect(chip.width, closeTo(4 * 7.2 + 46, 0.2));
      expect(chip.height, 32);
    },
  );

  testWidgets('ToneBanner grows to the 76 px save-error layout', (
    tester,
  ) async {
    await _pump(
      tester,
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 342,
          child: ToneBanner(
            role: ToneRole.rose,
            title: 'Your changes were not saved. Try again.',
            icon: 'circle-alert',
            actionLabel: 'Try again',
            onAction: _noop,
          ),
        ),
      ),
      size: const Size(390, 300),
    );
    final banner = tester.getRect(find.byType(ToneBanner));
    final title = tester.getRect(
      find.text('Your changes were not saved. Try again.'),
    );
    final button = tester.getRect(find.byType(ToneButton));
    expect(banner.height, 76);
    expect(title.top - banner.top, closeTo(29, 0.6));
    expect(title.height, 40);
    expect(button.height, 32);
    expect(button.width, greaterThanOrEqualTo(88));
    expect(button.right, banner.right - 12);
    expect(button.top - banner.top, closeTo(22, 0.6));
  });

  testWidgets(
    'ToneBanner still draws 52, 72 and 84 px for single-line states',
    (tester) async {
      await _pump(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 342,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ToneBanner(role: ToneRole.device, title: 'Paused'),
                ToneBanner(
                  role: ToneRole.amber,
                  title: 'Offline',
                  body: 'Retries later.',
                ),
                ToneBanner(
                  role: ToneRole.amber,
                  title: 'Offline',
                  body: 'Retries later.',
                  actionLabel: 'Retry',
                  onAction: _noop,
                ),
                ToneBanner(
                  role: ToneRole.amber,
                  title: 'Offline',
                  actionLabel: 'Retry',
                  onAction: _noop,
                ),
              ],
            ),
          ),
        ),
        size: const Size(390, 400),
      );
      final banners = find.byType(ToneBanner);
      expect(tester.getSize(banners.at(0)).height, 52);
      expect(tester.getSize(banners.at(1)).height, 72);
      expect(tester.getSize(banners.at(2)).height, 84);
      expect(tester.getSize(banners.at(3)).height, 52);
    },
  );

  testWidgets('ToneSheet phone border is inside and title sits at x=24', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showToneSheet<void>(
                  context,
                  title: 'Sync server address',
                  builder: (_) => const SizedBox(height: 120),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byKey(toneSheetKey));
    final title = tester.getRect(find.text('Sync server address'));
    expect(title.left - sheet.left, 24);
    expect(sheet.width, 390);
  });

  testWidgets('ToneSheet desktop side panel title is 32 px inside the frame', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showToneSheet<void>(
                  context,
                  title: 'Sync server address',
                  builder: (_) => const SizedBox(height: 120),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byKey(toneSidePanelKey));
    final title = tester.getRect(find.text('Sync server address'));
    expect(panel.width, 440);
    expect(title.left - panel.left, 32);
    expect(title.top - panel.top, 24);
  });

  testWidgets('showReviewSheet draws 44 px rows, 16 px gap and 44 px cancel', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showReviewSheet(
                  context,
                  title: 'Use this device\'s version?',
                  rows: const [
                    ToneReviewRow('This device', 'Work files · v8'),
                    ToneReviewRow('Synced version', 'Work files · v7'),
                  ],
                  commitLabel: 'Use this device',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final row1 = tester.getRect(find.text('This device'));
    final row2 = tester.getRect(find.text('Synced version'));
    expect(row2.top - row1.top, 44);
    final commitButton = tester.getRect(find.byType(ToneButton).first);
    final cancelButton = tester.getRect(find.byType(ToneButton).last);
    expect(commitButton.height, 50);
    expect(cancelButton.height, 44);
    expect(commitButton.top - row2.top, closeTo(48, 0.6));
    expect(cancelButton.top - commitButton.bottom, 8);
  });

  testWidgets('ToneButton short design heights keep a 44 px phone tap area', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      SizedBox(
        height: 200,
        child: Align(
          alignment: Alignment.topLeft,
          child: ToneButton(
            label: 'Details',
            kind: ToneButtonKind.quiet,
            compact: true,
            height: 32,
            onPressed: () => taps++,
          ),
        ),
      ),
    );
    final button = tester.getRect(find.byType(ToneButton));
    expect(button.height, 32);
    await tester.tapAt(button.center + const Offset(0, 21));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets(
    'ToneIconButton keeps its circle and paints the design dot halo',
    (tester) async {
      await _pump(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 100,
            height: 100,
            child: Center(
              child: ToneIconButton(
                icon: 'x',
                size: 30,
                iconSize: 14,
                onPressed: _noop,
              ),
            ),
          ),
        ),
      );
      final button = tester.getRect(find.byType(ToneIconButton));
      expect(button.size, const Size(30, 30));
      final halos = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where(
            (paint) =>
                paint.painter is HalftonePainter &&
                (paint.painter! as HalftonePainter).kind ==
                    HalftoneKind.buttonHalo,
          )
          .toList();
      expect(halos, hasLength(1));
      final halo = halos.single.painter! as HalftonePainter;
      expect(halo.opacity, 0.7);
      expect(halo.expand, 14);
      expect(halo.clipRadius, 0);
      expect(halo.excludeCenter, isFalse);
    },
  );

  test('TransferFormatters.formatBytes uses one decimal for sizes', () {
    expect(TransferFormatters.formatBytes(26424111765), '24.6 GB');
    expect(TransferFormatters.formatBytes(4294967296), '4.0 GB');
    expect(TransferFormatters.formatBytes(512), '512 B');
  });
}
