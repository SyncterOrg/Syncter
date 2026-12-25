import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/settings_sync_job.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sync/data/synced_settings_sync_service.dart';

class _FakeSettings implements SyncedSettingsSyncService {
  _FakeSettings(this.result);

  final SyncedSettingsSyncResult result;
  Completer<void>? gate;

  @override
  Future<SyncedSettingsSyncResult> syncDocuments() async {
    if (gate != null) await gate!.future;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFolderSync implements FolderSyncMetadataSyncService {
  _FakeFolderSync({this.unavailable = false});

  final bool unavailable;

  @override
  Future<FolderSyncMetadataSyncResult> sync() async =>
      FolderSyncMetadataSyncResult(cloudUnavailable: unavailable);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSharing implements SharingService {
  @override
  Future<void> publishIdentity() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

void main() {
  testWidgets('Syncing settings is a job and reports its result', (
    tester,
  ) async {
    final gate = Completer<void>();
    final settings = _FakeSettings(
      const SyncedSettingsSyncResult(
        pulledCount: 1,
        pushedCount: 1,
      ),
    )..gate = gate;
    final container = ProviderContainer(
      overrides: [
        syncedSettingsSyncServiceProvider.overrideWithValue(settings),
        folderSyncMetadataSyncServiceProvider.overrideWithValue(
          _FakeFolderSync(),
        ),
        sharingServiceProvider.overrideWithValue(_FakeSharing()),
      ],
    );
    addTearDown(container.dispose);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: _theme(),
          navigatorKey: rootNavigatorKey,
          home: KeyedSubtree(
            key: rootToastAnchorKey,
            child: const Scaffold(body: Center(child: Text('host'))),
          ),
        ),
      ),
    );
    await tester.pump();

    final run = container.read(settingsSyncJobProvider.notifier).run();
    await tester.pump();

    final active = container.read(activityJobsProvider);
    expect(active, hasLength(1));
    final job = active.single;
    expect(job.id, syncingSettingsJobId);
    expect(job.title, 'Syncing settings');
    expect(job.icon, 'cloud');
    expect(job.role, ToneRole.violet);

    // A second call while running reports it and does not duplicate the job.
    await container.read(settingsSyncJobProvider.notifier).run();
    await tester.pump();
    expect(container.read(activityJobsProvider), hasLength(1));
    expect(find.text('Sync is already running.'), findsOneWidget);

    gate.complete();
    await tester.runAsync(() => run);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(container.read(activityJobsProvider), isEmpty);
    expect(find.text('Sync complete.'), findsOneWidget);
    expect(find.text('2 changes'), findsOneWidget);
  });

  for (final (name, settings, pairsUnavailable, text) in [
    (
      'warns when signed out and stays silent on nothing',
      const SyncedSettingsSyncResult.skipped(),
      true,
      'Log in to the sync backend before syncing.',
    ),
    (
      'fails when the folder pairs did not sync',
      const SyncedSettingsSyncResult(pulledCount: 0, pushedCount: 0),
      true,
      'Sync failed. Check your connection and try again.',
    ),
  ]) {
    testWidgets('Syncing settings $name', (tester) async {
      final container = ProviderContainer(
        overrides: [
          syncedSettingsSyncServiceProvider.overrideWithValue(
            _FakeSettings(settings),
          ),
          folderSyncMetadataSyncServiceProvider.overrideWithValue(
            _FakeFolderSync(unavailable: pairsUnavailable),
          ),
          sharingServiceProvider.overrideWithValue(_FakeSharing()),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: _theme(),
            navigatorKey: rootNavigatorKey,
            home: KeyedSubtree(
              key: rootToastAnchorKey,
              child: const Scaffold(body: Center(child: Text('host'))),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.runAsync(
        () => container.read(settingsSyncJobProvider.notifier).run(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(find.text(text), findsOneWidget);
      expect(container.read(activityJobsProvider), isEmpty);
    });
  }
}
