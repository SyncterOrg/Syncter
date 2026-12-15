import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/data/mirrored_repository_sync_service.dart';
import 'package:syncter/src/features/sync/data/synced_settings_sync_service.dart';
import 'package:syncter/src/features/sync/presentation/sync_conflicts_screen.dart';

class _FakeMirror implements MirroredRepositorySyncService {
  final List<String> keepLocalCalls = [];
  bool resolved = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> keepLocalVersion(String conflictId) async {
    keepLocalCalls.add(conflictId);
    resolved = true;
  }

  @override
  Future<void> applySyncedVersion(String conflictId) async {
    resolved = true;
  }

  @override
  Future<void> dismissConflict(String conflictId) async {
    resolved = true;
  }
}

const _localRepo = RepositoryConfig(
  id: 'local-repo',
  name: 'Work files',
  path: 'workfiles',
  password: '',
  type: 'cloud',
);

const _serverRepo = RepositoryConfig(
  id: 'server-repo',
  name: 'Work files',
  path: 'workfiles',
  password: '',
  type: 'cloud',
);

final _conflict = MirroredRepositoryConflict(
  id: 'conflict-1',
  provider: 'Cloudflare R2',
  remoteName: 'workfiles',
  localRepository: _localRepo,
  serverRepository: _serverRepo,
  serverVersion: 7,
  updatedAt: 1765703520,
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int tries = 200,
}) async {
  for (var i = 0; i < tries && !condition(); i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(condition(), isTrue);
}

void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    required _FakeMirror mirror,
    bool empty = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mirroredRepositorySyncServiceProvider.overrideWithValue(mirror),
          mirroredRepositoryConflictsProvider.overrideWith((ref) async {
            if (empty || mirror.resolved) {
              return const <MirroredRepositoryConflict>[];
            }
            return [_conflict];
          }),
          mirroredRepositoryConflictCountProvider.overrideWith((ref) async {
            if (empty || mirror.resolved) return 0;
            return 1;
          }),
          totalSyncConflictCountProvider.overrideWith((ref) async {
            if (empty || mirror.resolved) return 0;
            return 1;
          }),
          syncedSettingsSyncServiceProvider.overrideWithValue(_NoopSettings()),
          syncedSettingsConflictsProvider.overrideWith(
            (ref) async => const <SyncedSettingsConflict>[],
          ),
          syncedSettingsConflictCountProvider.overrideWith((ref) async => 0),
        ],
        child: MaterialApp(theme: _theme(), home: const SyncConflictsScreen()),
      ),
    );
    await tester.pump();
  }

  testWidgets('conflicts list shows readable comparison cards', (tester) async {
    final mirror = _FakeMirror();
    await pumpScreen(tester, mirror: mirror);
    await _waitFor(
      tester,
      () => find.text('Use this device').evaluate().isNotEmpty,
    );

    expect(find.text('Sync conflicts'), findsOneWidget);
    expect(find.text('Choose which version to keep.'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('Work files'), findsOneWidget);
    expect(find.text('Cloudflare R2 · workfiles · v7'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Synced version'), findsOneWidget);
    expect(find.text('Use synced version'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('empty conflicts show the done state and Check again', (
    tester,
  ) async {
    await pumpScreen(tester, mirror: _FakeMirror(), empty: true);
    await _waitFor(
      tester,
      () => find.text('No conflicts waiting').evaluate().isNotEmpty,
    );
    expect(
      find.text(
        'A conflict appears when the same backup location or setting was '
        'changed on two devices before they synced.',
      ),
      findsOneWidget,
    );
    expect(find.text('CHECK AGAIN'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('choosing a side opens a review sheet, then shows a toast', (
    tester,
  ) async {
    final mirror = _FakeMirror();
    await pumpScreen(tester, mirror: mirror);
    await _waitFor(
      tester,
      () => find.text('Use this device').evaluate().isNotEmpty,
    );

    await tester.tap(find.text('Use this device'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.text("Use this device's version?"), findsOneWidget);
    expect(
      find.text(
        'This replaces the synced backup "Work files" with the details on '
        'this device. Other devices will receive these details next time '
        'they sync.',
      ),
      findsOneWidget,
    );
    expect(find.text('This device'), findsWidgets);
    expect(find.text('Synced version'), findsWidgets);
    expect(mirror.keepLocalCalls, isEmpty);

    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsNothing);
    expect(mirror.keepLocalCalls, isEmpty);
    expect(
      find.text('Kept the local backup details and pushed them to sync.'),
      findsNothing,
    );

    await tester.tap(find.text('Use this device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USE THIS DEVICE'));
    await tester.pump();
    await _waitFor(tester, () => mirror.keepLocalCalls.isNotEmpty);
    expect(mirror.keepLocalCalls, ['conflict-1']);
    await tester.pump();
    expect(
      find.text('Kept the local backup details and pushed them to sync.'),
      findsOneWidget,
    );
    expect(find.text('No conflicts waiting'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

class _NoopSettings implements SyncedSettingsSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
