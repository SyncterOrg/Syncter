import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

Future<BuildContext> _pumpHost(
  WidgetTester tester, {
  Size size = const Size(390, 844),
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
      home: const Scaffold(body: Center(child: Text('host'))),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

void main() {
  testWidgets('plain toast action runs once and closes the toast', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var retries = 0;
    showToneToast(
      context,
      message: "Couldn't refresh",
      type: ToneToastType.error,
      actionLabel: 'Retry',
      onAction: () => retries++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('RETRY'), findsOneWidget);

    await tester.tap(find.text('RETRY'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(retries, 1);
    expect(find.text("Couldn't refresh"), findsNothing);

    // Expiry after the tap must not call the action again.
    await tester.pump(const Duration(seconds: 7));
    expect(retries, 1);
  });

  testWidgets('undo toast commits when it expires', (tester) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    var undos = 0;
    Future<void>? closed;
    closed = showUndoToast(
      context,
      message: 'Backup deleted',
      sub: 'Old laptop · 12 versions',
      duration: const Duration(seconds: 6),
      onCommit: () => commits++,
      onUndo: () => undos++,
    );
    await tester.pump();
    // First frame after the overlay entry mounts starts the ticker.
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Backup deleted'), findsOneWidget);
    expect(find.text('UNDO'), findsOneWidget);
    expect(commits, 0);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(commits, 1);
    expect(undos, 0);
    expect(find.text('Backup deleted'), findsNothing);
    await expectLater(closed, completes);
  });

  testWidgets('undo cancels the commit', (tester) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    var undos = 0;
    final closed = showUndoToast(
      context,
      message: 'Backup deleted',
      onCommit: () => commits++,
      onUndo: () => undos++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(undos, 1);
    expect(commits, 0);
    await tester.pump(const Duration(seconds: 7));
    expect(commits, 0);
    await expectLater(closed, completes);
    expect(find.text('Backup deleted'), findsNothing);
  });

  testWidgets('dispose before expiry commits the confirmed action', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    final closed = showUndoToast(
      context,
      message: 'Backup deleted',
      duration: const Duration(seconds: 6),
      onCommit: () => commits++,
    );
    await tester.pump();
    expect(commits, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(commits, 1);
    await expectLater(closed, completes);
  });

  testWidgets('toasts stack newest on top and keep at most three', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    final futures = <Future<void>>[];
    for (final name in ['one', 'two', 'three', 'four']) {
      futures.add(
        showUndoToast(
          context,
          message: name,
          duration: const Duration(seconds: 6),
          onCommit: () {},
        ),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(find.text('one'), findsNothing);
    expect(find.text('two'), findsOneWidget);
    expect(find.text('three'), findsOneWidget);
    expect(find.text('four'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('four')).dy,
      lessThan(tester.getTopLeft(find.text('two')).dy),
    );
    await expectLater(futures.first, completes);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone toast sits above the tab bar at 358 px wide', (
    tester,
  ) async {
    final context = await _pumpHost(tester, size: const Size(390, 844));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.width, 358);
    expect(rect.left, 16);
    expect(rect.bottom, 844 - 84);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop toast sits bottom-right at x = width - 420', (
    tester,
  ) async {
    final context = await _pumpHost(tester, size: const Size(1200, 800));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.width, 390);
    expect(rect.left, 1200 - 420);
    expect(rect.right, 1200 - 30);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('showToneToast renders every type', (tester) async {
    final context = await _pumpHost(tester);
    showToneToast(context, message: 'Saved', type: ToneToastType.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 50));

    showToneToast(context, message: 'Heads up', type: ToneToastType.warning);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Heads up'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));

    showToneToast(context, message: 'Failed', type: ToneToastType.error);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Failed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('ToneRole is available to toast callers', () {
    expect(ToneRole.rose.accent(Brightness.dark), ToneRole.rose.start);
  });
  testWidgets('a fourth toast commits the pushed-out oldest exactly once', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    final futures = <Future<void>>[];
    futures.add(
      showUndoToast(
        context,
        message: 'one',
        duration: const Duration(seconds: 6),
        onCommit: () => commits++,
      ),
    );
    await tester.pump();
    for (final name in ['two', 'three', 'four']) {
      futures.add(
        showUndoToast(
          context,
          message: name,
          duration: const Duration(seconds: 6),
          onCommit: () {},
        ),
      );
      await tester.pump();
    }
    expect(commits, 1);
    await expectLater(futures.first, completes);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(commits, 1);
    await tester.pumpWidget(const SizedBox());
    expect(commits, 1);
  });

  testWidgets('undo prevents commit even when the tree later disposes', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    var undos = 0;
    final closed = showUndoToast(
      context,
      message: 'Backup deleted',
      onCommit: () => commits++,
      onUndo: () => undos++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect([commits, undos], [0, 1]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect([commits, undos], [0, 1]);
    await expectLater(closed, completes);
  });

  testWidgets('toast action is an enabled button with a tap action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final context = await _pumpHost(tester);
    var undos = 0;
    unawaited(
      showUndoToast(
        context,
        message: 'Backup deleted',
        onCommit: () {},
        onUndo: () => undos++,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Undo')),
      isSemantics(
        label: 'Undo',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(find.bySemanticsLabel('Undo'));
    await tester.pump();
    expect(undos, 1);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testWidgets('toast with a sub line is 60 px high and above the tab bar', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    unawaited(
      showUndoToast(
        context,
        message: 'Backup deleted',
        sub: 'Old laptop · 12 versions',
        onCommit: () {},
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.height, 60);
    expect(rect.bottom, 844 - 84);
    await tester.pumpWidget(const SizedBox());
  });
}
