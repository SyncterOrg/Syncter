import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/core/widgets/tone/halftone_painter.dart';

const _tabs = <Widget>[
  Center(child: Text('files-root')),
  Center(child: Text('backup-root')),
  Center(child: Text('settings-root')),
];

Future<void> _pumpShell(
  WidgetTester tester, {
  required Size size,
  int tab = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          ref.read(threeTabIndexProvider).value = tab;
          return MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: const ThreeTabShell(debugTabs: _tabs),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _hasHalftone(WidgetTester tester, HalftoneKind kind) {
  return tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .any(
        (paint) =>
            paint.painter is HalftonePainter &&
            (paint.painter! as HalftonePainter).kind == kind,
      );
}

void main() {
  testWidgets('phone T6 tab bar keeps labels, semantics and selection', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpShell(tester, size: const Size(390, 844), tab: 1);

    expect(find.bySemanticsLabel('Files'), findsOneWidget);
    expect(find.bySemanticsLabel('Backup'), findsOneWidget);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Backup')),
      isSemantics(
        label: 'Backup',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Files')),
      isSemantics(
        label: 'Files',
        isButton: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );
    expect(_hasHalftone(tester, HalftoneKind.tabFloor), isTrue);
    expect(_hasHalftone(tester, HalftoneKind.iconSpot), isTrue);

    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('settings-root'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Settings')),
      isSemantics(
        label: 'Settings',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets(
    'desktop RL1 rail is 72 px with markers, tooltips and semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpShell(tester, size: const Size(1280, 800), tab: 1);

      expect(find.byTooltip('Files'), findsOneWidget);
      expect(find.byTooltip('Backup'), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.bySemanticsLabel('Backup'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Backup')),
        isSemantics(
          label: 'Backup',
          isButton: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );
      expect(_hasHalftone(tester, HalftoneKind.railMarker), isTrue);
      expect(_hasHalftone(tester, HalftoneKind.iconSpot), isTrue);

      // The rail owns the left 72 px; the content column starts after it.
      final center = tester.getCenter(find.bySemanticsLabel('Backup'));
      expect(center.dx, closeTo(36, 1));
      final contentLeft = tester.getTopLeft(find.text('backup-root')).dx;
      expect(contentLeft, greaterThanOrEqualTo(72));

      await tester.tap(find.bySemanticsLabel('Files'));
      await tester.pumpAndSettle();
      expect(find.text('files-root'), findsOneWidget);
      semantics.dispose();
    },
  );
  testWidgets('phone T6 tab bar has no overflow at 320 px and 1.3x text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return MaterialApp(
              theme: AppThemeBuilder.build(
                preset: AppThemeCatalog.presets.first,
                brightness: Brightness.light,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const ThreeTabShell(debugTabs: _tabs),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Backup'), findsOneWidget);
  });
}
