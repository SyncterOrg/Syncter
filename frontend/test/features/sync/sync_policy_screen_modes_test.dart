import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/widgets/tone/tone_toggle.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';
import 'package:syncter/src/features/sync/presentation/sync_policy_screen.dart';

import '../../support/fake_scheduler_ffi.dart';

void main() {
  late AppDatabase database;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  /// Pumps the screen and waits for the loaded form.
  Future<void> openScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: SyncPolicyScreen(repositoryId: 'repo-1'),
        ),
      ),
    );
    // Loading reads the policy from the database; wait for the form.
    for (var i = 0; i < 60 && find.text('SAVE').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(find.text('SAVE'), findsOneWidget);
  }

  /// The retention switches come first in the form; the first one is the
  /// cleanup switch.
  ToneToggle cleanupSwitch(WidgetTester tester) =>
      tester.widget<ToneToggle>(find.byType(ToneToggle).first);

  testWidgets('Sync rules is the screen title', (tester) async {
    await openScreen(tester);

    expect(find.text('Sync rules'), findsOneWidget);
    expect(find.text('Sync'), findsNothing);
  });

  testWidgets('a backup location offers backups only', (tester) async {
    await openScreen(tester);

    expect(find.text('One-way'), findsNothing);
    expect(find.text('Two-way'), findsNothing);
    expect(find.text('Direction'), findsNothing);
    expect(find.text('Conflict resolution'), findsNothing);
    expect(
      find.text('To mirror or two-way sync a folder, add a folder sync pair.'),
      findsOneWidget,
    );
  });

  testWidgets('turning cleanup on asks for confirmation first', (tester) async {
    await openScreen(tester);
    expect(find.text('Clean up old versions weekly'), findsOneWidget);

    await tester.tap(find.byType(ToneToggle).first);
    await tester.pumpAndSettle();

    expect(find.text('Clean up old versions?'), findsOneWidget);
    expect(find.text('Hourly'), findsWidgets);
    expect(
      find.text(
        "Versions outside these keep counts will be deleted at the next "
        "weekly cleanup. Deleted versions can't be restored.",
      ),
      findsOneWidget,
    );
    expect(cleanupSwitch(tester).value, isFalse);

    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    expect(find.text('Clean up old versions?'), findsNothing);
    expect(cleanupSwitch(tester).value, isFalse);
  });

  testWidgets('Turn on arms the weekly cleanup', (tester) async {
    await openScreen(tester);

    await tester.tap(find.byType(ToneToggle).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('TURN ON'));
    await tester.pumpAndSettle();

    expect(find.text('Clean up old versions?'), findsNothing);
    expect(cleanupSwitch(tester).value, isTrue);
  });

  testWidgets('saving keeps the folders and the settings not shown', (
    tester,
  ) async {
    const saved = SyncPolicy(
      trigger: SyncTrigger.scheduled,
      cronExpression: '0 */4 * * *',
      syncSources: ['/Users/me/Documents', '/Users/me/Pictures'],
      network: NetworkConstraint.unmeteredOnly,
    );
    final policies = container.read(syncPolicyServiceProvider);
    await tester.runAsync(() => policies.savePolicy('repo-1', saved));
    await openScreen(tester);

    // No text field for the schedule: the same three choices as the plan.
    expect(find.text('Cron expression'), findsNothing);
    expect(find.text('Every hour'), findsOneWidget);
    expect(find.text('Every day'), findsOneWidget);
    await tester.tap(find.text('Every week'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '');
    await tester.tap(find.text('SAVE'));
    late SyncPolicy after;
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        after = await policies.getPolicy('repo-1');
      });
      await tester.pump();
      if (after.cronExpression == '@weekly') break;
    }
    expect(after.cronExpression, '@weekly');
    expect(after.syncSources, saved.syncSources);
    expect(after.network, NetworkConstraint.unmeteredOnly);
    expect(after.retention.keepHourly, saved.retention.keepHourly);
  });

  testWidgets('a phone does not offer the file change trigger', (tester) async {
    for (final (platform, offered) in [
      (TargetPlatform.android, findsNothing),
      (TargetPlatform.iOS, findsNothing),
      (TargetPlatform.linux, findsOneWidget),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(const SizedBox());
      await openScreen(tester);
      expect(find.text('File change'), offered, reason: '$platform');
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a file change plan of a computer says so on a phone', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final policies = container.read(syncPolicyServiceProvider);
    await tester.runAsync(
      () => policies.savePolicy(
        'repo-1',
        const SyncPolicy(trigger: SyncTrigger.onFileChange),
      ),
    );
    await openScreen(tester);

    const note = 'Does not run on this phone. Choose another one.';
    expect(find.text('File change'), findsOneWidget);
    expect(find.text(note), findsOneWidget);
    expect(find.text('Run when files change'), findsNothing);

    // The other choice can be taken back until it is saved.
    await tester.tap(find.text('Scheduled'));
    await tester.pump();
    expect(find.text('Every hour'), findsOneWidget);
    expect(find.text(note), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a keep count can not be negative', (tester) async {
    await openScreen(tester);

    await tester.enterText(find.byType(TextField).first, '-');
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    await tester.enterText(find.byType(TextField).first, '-3');
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '3',
    );
  });

  testWidgets('saving sync rules wakes the native scheduler', (tester) async {
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerWake', (_) => schedulerOk({'woken': true}));
    final local = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        schedulerTransportProvider.overrideWithValue(SchedulerTransport(ffi)),
      ],
    );
    addTearDown(local.dispose);
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: local,
        child: const MaterialApp(
          home: SyncPolicyScreen(repositoryId: 'repo-1'),
        ),
      ),
    );
    for (var i = 0; i < 60 && find.text('SAVE').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(find.text('SAVE'), findsOneWidget);
    await tester.tap(find.text('SAVE'));
    for (
      var i = 0;
      i < 60 && ffi.callsFor('SyncterSchedulerWake').isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(ffi.callsFor('SyncterSchedulerWake'), hasLength(1));
  });
}
