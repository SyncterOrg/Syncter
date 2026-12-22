import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  int tab = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          ref.read(threeTabIndexProvider).value = tab;
          return const MaterialApp(home: ThreeTabShell(debugTabs: _tabs));
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _halftone(HalftoneKind kind) {
  return find.byWidgetPredicate(
    (widget) =>
        widget is CustomPaint &&
        widget.painter is HalftonePainter &&
        (widget.painter! as HalftonePainter).kind == kind,
  );
}

void main() {
  testWidgets('the phone tab floor glides to the new tab over 240 ms', (
    tester,
  ) async {
    await _pumpShell(tester, size: const Size(400, 800));
    final floor = _halftone(HalftoneKind.tabFloor);
    final filesX = tester.getCenter(find.text('Files')).dx;
    final backupX = tester.getCenter(find.text('Backup')).dx;
    expect(tester.getCenter(floor).dx, closeTo(filesX, 1));

    await tester.tap(find.text('Backup'));
    await tester.pump();
    final startX = tester.getCenter(floor).dx;
    await tester.pump(const Duration(milliseconds: 120));
    final midX = tester.getCenter(floor).dx;
    await tester.pumpAndSettle();
    final endX = tester.getCenter(floor).dx;

    expect(startX, closeTo(filesX, 1));
    expect(midX, greaterThan(filesX + 1));
    expect(midX, lessThan(backupX - 1));
    expect(endX, closeTo(backupX, 1));
  });

  testWidgets('the desktop rail marker glides to the new tab over 240 ms', (
    tester,
  ) async {
    await _pumpShell(tester, size: const Size(1000, 800));
    final marker = _halftone(HalftoneKind.railMarker);
    final filesY = tester.getCenter(find.byTooltip('Files')).dy;
    final settingsY = tester.getCenter(find.byTooltip('Settings')).dy;
    expect(tester.getCenter(marker).dy, closeTo(filesY, 1));

    await tester.tap(find.byTooltip('Settings'));
    await tester.pump();
    final startY = tester.getCenter(marker).dy;
    await tester.pump(const Duration(milliseconds: 120));
    final midY = tester.getCenter(marker).dy;
    await tester.pumpAndSettle();
    final endY = tester.getCenter(marker).dy;

    expect(startY, closeTo(filesY, 1));
    expect(midY, greaterThan(filesY + 1));
    expect(midY, lessThan(settingsY - 1));
    expect(endY, closeTo(settingsY, 1));
  });

  testWidgets('reduced motion snaps the tab floor to the new tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 0;
            return MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ThreeTabShell(debugTabs: _tabs),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final floor = _halftone(HalftoneKind.tabFloor);
    final backupX = tester.getCenter(find.text('Backup')).dx;

    await tester.tap(find.text('Backup'));
    await tester.pump();
    expect(tester.getCenter(floor).dx, closeTo(backupX, 1));
  });

  testWidgets('tab content cross-fades over 160 ms in both directions', (
    tester,
  ) async {
    await _pumpShell(tester, size: const Size(400, 800));
    await tester.tap(find.text('Backup'));
    await tester.pump();

    // Offstage tabs are still mounted, so walk up from the text directly.
    double opacityOf(String text) {
      final element = tester.element(find.text(text, skipOffstage: false));
      Opacity? slot;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is Opacity) {
          slot = ancestor.widget as Opacity;
          return false;
        }
        return true;
      });
      return slot!.opacity;
    }

    expect(opacityOf('backup-root'), lessThan(0.1));
    expect(opacityOf('files-root'), closeTo(1, 0.01));

    await tester.pump(const Duration(milliseconds: 80));
    final incoming = opacityOf('backup-root');
    final outgoing = opacityOf('files-root');
    expect(incoming, greaterThan(0.2));
    expect(incoming, lessThan(0.95));
    expect(outgoing, greaterThan(0.05));
    expect(outgoing, lessThan(0.5));

    await tester.pump(const Duration(milliseconds: 160));
    expect(opacityOf('backup-root'), closeTo(1, 0.01));
    expect(opacityOf('files-root'), closeTo(0, 0.01));
  });
}
