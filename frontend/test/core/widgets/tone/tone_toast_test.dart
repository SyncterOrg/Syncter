import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('RETRY'), findsOneWidget);

    await tester.tap(find.text('RETRY'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 240));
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
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Backup deleted'), findsOneWidget);
    expect(find.text('UNDO'), findsOneWidget);
    expect(commits, 0);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(commits, 1);
    expect(undos, 0);
    await tester.pump(const Duration(milliseconds: 240));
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
    await tester.pump(const Duration(milliseconds: 240));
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

  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  ]) {
    testWidgets('an app that goes ${state.name} runs the waiting action', (
      tester,
    ) async {
      final context = await _pumpHost(tester);
      var commits = 0;
      var undos = 0;
      unawaited(
        showUndoToast(
          context,
          message: 'Signed out',
          onCommit: () => commits++,
          onUndo: () => undos++,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(commits, 0);
      tester.binding.handleAppLifecycleStateChanged(state);
      expect(commits, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(find.text('Signed out'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      expect(commits, 1);
      expect(undos, 0);
    });
  }

  testWidgets('an action resolved before its first frame leaves no toast', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    unawaited(
      showUndoToast(context, message: 'one', onCommit: () => commits++),
    );
    await commitWaitingToasts();
    expect(commits, 1);
    await tester.pump();
    await tester.pump();
    expect(find.text('one'), findsNothing);
  });

  testWidgets('quitting waits for the actions it starts', (tester) async {
    final context = await _pumpHost(tester);
    final work = Completer<void>();
    unawaited(
      showUndoToast(context, message: 'one', onCommit: () => work.future),
    );
    await tester.pump();
    var done = false;
    unawaited(commitWaitingToasts().then((_) => done = true));
    await tester.pump(const Duration(seconds: 1));
    expect(done, isFalse);
    work.complete();
    await tester.pump();
    expect(done, isTrue);

    // A server that never answers does not hold the app open.
    unawaited(
      showUndoToast(
        context,
        message: 'two',
        onCommit: () => Completer<void>().future,
      ),
    );
    await tester.pump();
    done = false;
    unawaited(commitWaitingToasts().then((_) => done = true));
    await tester.pump(const Duration(seconds: 6));
    expect(done, isTrue);
  });

  testWidgets('a newer toast replaces the older one and commits it', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    final first = showUndoToast(
      context,
      message: 'one',
      duration: const Duration(seconds: 6),
      onCommit: () => commits++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('one'), findsOneWidget);

    final second = showUndoToast(
      context,
      message: 'two',
      duration: const Duration(seconds: 6),
      onCommit: () {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(commits, 1);
    expect(find.text('one'), findsNothing);
    expect(find.text('two'), findsOneWidget);
    await expectLater(first, completes);

    // Another show replaces the second too; only newest stays on screen.
    unawaited(
      showUndoToast(
        context,
        message: 'three',
        duration: const Duration(seconds: 6),
        onCommit: () {},
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('two'), findsNothing);
    expect(find.text('three'), findsOneWidget);
    await expectLater(second, completes);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a plain message waits for the undo toast', (tester) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    unawaited(
      showUndoToast(context, message: 'Deleted', onCommit: () => commits++),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    showToneToast(context, message: 'first', type: ToneToastType.success);
    showToneToast(context, message: 'second', type: ToneToastType.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(commits, 0);
    expect(find.text('Deleted'), findsOneWidget);
    expect(find.text('second'), findsNothing);

    // Undo still works, and only the newest message shows after it.
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(commits, 0);
    expect(find.text('Deleted'), findsNothing);
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);

    // The end of the countdown brings the message too.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 240));
    unawaited(
      showUndoToast(context, message: 'Deleted', onCommit: () => commits++),
    );
    showToneToast(context, message: 'third', type: ToneToastType.success);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 240));
    expect(commits, 1);
    expect(find.text('third'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone toast without a tab bar sits 24 px above the bottom', (
    tester,
  ) async {
    final context = await _pumpHost(tester, size: const Size(390, 844));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.width, 358);
    expect(rect.left, 16);
    expect(rect.bottom, 844 - 24);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone toast in the shell sits above the tab bar or the pill', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    Future<BuildContext> pumpScope({required bool pillVisible}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: ToneToastScope(
            tabBar: true,
            pillVisible: pillVisible,
            child: const Scaffold(body: Center(child: Text('host'))),
          ),
        ),
      );
      return tester.element(find.byType(Scaffold));
    }

    var context = await pumpScope(pillVisible: false);
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 84);
    await tester.pumpWidget(const SizedBox());

    context = await pumpScope(pillVisible: true);
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    // The shell pill top is safeBottom + 86 + 58 = 144; the toast clears it
    // by 16 px (design).
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 160);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop toast sits bottom-right at x = width - 420', (
    tester,
  ) async {
    final context = await _pumpHost(tester, size: const Size(1200, 800));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.width, 390);
    expect(rect.left, 1200 - 420);
    expect(rect.right, 1200 - 30);
    expect(rect.top, 800 - 100);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('showToneToast renders every type', (tester) async {
    final context = await _pumpHost(tester);
    showToneToast(context, message: 'Saved', type: ToneToastType.success);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 50));

    showToneToast(context, message: 'Heads up', type: ToneToastType.warning);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Heads up'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));

    showToneToast(context, message: 'Failed', type: ToneToastType.error);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Failed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('ToneRole is available to toast callers', () {
    expect(ToneRole.rose.accent(Brightness.dark), ToneRole.rose.start);
  });
  testWidgets('a replaced toast commits exactly once', (tester) async {
    final context = await _pumpHost(tester);
    var commits = 0;
    final first = showUndoToast(
      context,
      message: 'one',
      duration: const Duration(seconds: 6),
      onCommit: () => commits++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    unawaited(
      showUndoToast(
        context,
        message: 'two',
        duration: const Duration(seconds: 6),
        onCommit: () {},
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(commits, 1);
    await expectLater(first, completes);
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
    await tester.pump(const Duration(milliseconds: 240));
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
    await tester.pump(const Duration(milliseconds: 240));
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
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 240));
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.height, 60);
    expect(rect.bottom, 844 - 24);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pill that appears while a toast shows lifts it clear', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    Future<void> pumpScope({required bool pillVisible}) => tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ToneToastScope(
          tabBar: true,
          pillVisible: pillVisible,
          child: const Scaffold(body: Center(child: Text('host'))),
        ),
      ),
    );

    await pumpScope(pillVisible: false);
    final context = tester.element(find.byType(Scaffold));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 84);

    // The pill shows while the toast is still on screen: the toast moves up.
    await pumpScope(pillVisible: true);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 160);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a toast on a root-pushed screen ignores the shell scope', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ToneToastScope(
          tabBar: true,
          pillVisible: true,
          child: const Scaffold(body: Center(child: Text('shell'))),
        ),
      ),
    );
    final rootNavigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    rootNavigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Center(child: Text('pushed'))),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('pushed'));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 24);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop toast with the pill clears it by 16 px', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ToneToastScope(
          tabBar: true,
          pillVisible: true,
          child: const Scaffold(body: Center(child: Text('host'))),
        ),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 240));
    final rect = tester.getRect(find.byType(ToneToast));
    expect(rect.right, 1440 - 30);
    // Desktop pill: 58 px tall, 34 px above the bottom -> top at 900 - 92.
    expect(rect.bottom, 900 - 108);
    expect(900 - 92 - rect.bottom, 16);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone toast sits above the keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(viewInsets: const EdgeInsets.only(bottom: 300)),
          child: child!,
        ),
        home: const Scaffold(body: Center(child: Text('host'))),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 300 - 24);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('toast is a live region and Undo works from the keyboard', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const Scaffold(body: Center(child: TextField())),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    var commits = 0;
    var undos = 0;
    unawaited(
      showUndoToast(
        context,
        message: 'Backup deleted',
        sub: 'Old laptop · 12 versions',
        onCommit: () => commits++,
        onUndo: () => undos++,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    final node = tester.getSemantics(
      find.bySemanticsLabel('Backup deleted. Old laptop · 12 versions'),
    );
    expect(node.getSemanticsData().flagsCollection.isLiveRegion, isTrue);

    // Focus the field; one Tab reaches the toast's Undo button.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect([commits, undos], [0, 1]);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });
}
