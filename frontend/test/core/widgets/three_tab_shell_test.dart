import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/app_destination.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';

const _tabs = <Widget>[
  Center(child: Text('files-root')),
  Center(child: Text('backup-root')),
  Center(child: Text('settings-root')),
];

Future<void> _pumpShell(
  WidgetTester tester, {
  int tab = 1,
  Size size = const Size(400, 800),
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

Future<void> _pushBackupPages(WidgetTester tester, int count) async {
  for (var i = 1; i <= count; i++) {
    backupNavigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: Text('backup-page-$i')),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _pushFilesPage(WidgetTester tester) async {
  filesNavigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('files-page')),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('palette "Go to Backups" destination maps to the Backup tab', () {
    expect(threeTabIndexFor(AppDestination.dashboard), 1);
    expect(threeTabIndexFor(AppDestination.backup), 1);
    expect(threeTabIndexFor(AppDestination.restore), 1);
    expect(threeTabIndexFor(AppDestination.browse), 0);
    expect(threeTabIndexFor(AppDestination.settings), 2);
  });

  testWidgets('desktop rail icons keep their 22 px size', (tester) async {
    await _pumpShell(tester, size: const Size(1280, 800));

    final glyphs = find.byType(QuietGlyph);
    expect(glyphs, findsNWidgets(3));
    for (final glyph in glyphs.evaluate()) {
      expect(tester.getSize(find.byWidget(glyph.widget)), const Size(22, 22));
    }
  });

  testWidgets('desktop rail draws no logo above the tabs (rail)', (
    tester,
  ) async {
    await _pumpShell(tester, size: const Size(1280, 800));
    // The three tab glyphs are the only SVGs in the rail; the wordmark lives
    // in the desktop title bar, matching the rail design.
    expect(find.byType(SvgPicture), findsNWidgets(3));
  });

  testWidgets('re-tapping the active Backup tab pops its stack to root', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pushBackupPages(tester, 2);
    expect(find.text('backup-page-2'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Backup'));
    await tester.pumpAndSettle();

    expect(find.text('backup-page-1'), findsNothing);
    expect(find.text('backup-page-2'), findsNothing);
    expect(find.text('backup-root'), findsOneWidget);
    expect(backupNavigatorKey.currentState!.canPop(), isFalse);
  });

  testWidgets('one system back press pops exactly one Backup page', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pushBackupPages(tester, 2);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('backup-page-2'), findsNothing);
    expect(find.text('backup-page-1'), findsOneWidget);
  });

  testWidgets('returning from a pushed flow reuses the mounted shell', (
    tester,
  ) async {
    await _pumpShell(tester, tab: 2);
    final rootNavigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    rootNavigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('sign-in')),
      ),
    );
    await tester.pumpAndSettle();

    returnToThreeTabShell(rootNavigator);
    await tester.pumpAndSettle();

    expect(find.text('sign-in'), findsNothing);
    expect(find.byType(ThreeTabShell), findsOneWidget);
    expect(find.text('settings-root'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pushed Files page keeps the tab bar visible', (tester) async {
    await _pumpShell(tester);
    await _pushFilesPage(tester);

    expect(find.text('Files'), findsOneWidget);
    expect(find.bySemanticsLabel('Files'), findsOneWidget);
  });

  testWidgets('re-tapping the active Files tab pops its stack to root', (
    tester,
  ) async {
    await _pumpShell(tester, tab: 0);
    await _pushFilesPage(tester);
    expect(filesNavigatorKey.currentState!.canPop(), isTrue);

    await tester.tap(find.bySemanticsLabel('Files'));
    await tester.pumpAndSettle();

    expect(find.text('files-page'), findsNothing);
    expect(filesNavigatorKey.currentState!.canPop(), isFalse);
  });

  testWidgets('system back leaves a hidden Files stack untouched', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pushFilesPage(tester);

    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(filesNavigatorKey.currentState!.canPop(), isTrue);
  });

  testWidgets('the Files stack survives a resize across 760 px', (
    tester,
  ) async {
    await _pumpShell(tester);
    await _pushFilesPage(tester);
    expect(filesNavigatorKey.currentState!.canPop(), isTrue);

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();

    expect(filesNavigatorKey.currentState!.canPop(), isTrue);
  });

  testWidgets('a running job shows the job pill and opens the job list', (
    tester,
  ) async {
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
            onCancel: () async {},
          ),
        );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return const MaterialApp(home: ThreeTabShell(debugTabs: _tabs));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(activityPillKey), findsOneWidget);
    expect(find.text(' · 18%'), findsOneWidget);

    // The pill floats above the tab bar, never covering it.
    final pill = tester.getRect(find.byKey(activityPillKey));
    final tabBarTop = tester.getTopLeft(find.bySemanticsLabel('Backup')).dy;
    expect(pill.bottom, lessThanOrEqualTo(tabBarTop));

    await tester.tap(find.byKey(activityPillKey));
    await tester.pumpAndSettle();

    expect(find.byKey(activityListKey), findsOneWidget);
    expect(find.text('Open Activity'), findsOneWidget);

    // Job list closes on an outside tap.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byKey(activityListKey), findsNothing);
    expect(find.byKey(activityPillKey), findsOneWidget);

    // Job list closes on Escape.
    await tester.tap(find.byKey(activityPillKey));
    await tester.pumpAndSettle();
    expect(find.byKey(activityListKey), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(activityListKey), findsNothing);

    // With the keyboard open the pill is hidden so it never covers the field.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsOneWidget);
  });

  testWidgets('phone toast clears the job pill and never overlaps it', (
    tester,
  ) async {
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
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return MaterialApp(home: const ThreeTabShell(debugTabs: _tabs));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.text('backup-root'));
    unawaited(showUndoToast(context, message: 'Deleted', onCommit: () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    final pill = tester.getRect(find.byKey(activityPillKey));
    final toast = tester.getRect(find.byType(ToneToast));
    expect(toast.bottom, lessThanOrEqualTo(pill.top));
    expect(pill.top - toast.bottom, 16);
    await tester.pumpWidget(const SizedBox());
  });
}
