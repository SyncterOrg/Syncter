import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/snapshot_manage_screen.dart';
import 'package:syncter/src/core/widgets/tone/tone_checkbox.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/maa/Backups',
);

class _FakeRepo implements FFIRepository {
  int forgetCalls = 0;
  List<String> forgottenIds = [];
  final List<List<String>> forgottenBatches = [];
  int rewriteCalls = 0;
  List<String>? rewrittenPaths;
  int applyCalls = 0;
  int previewCalls = 0;
  List<String> removedIds = ['snapshot-new', 'snapshot-old'];
  final filters = <Map<String, dynamic>?>[];
  Object? forgetError;
  Object? rewriteError;

  @override
  Future<List<String>> forgetSnapshots({
    required List<String> snapshotIds,
    required String backupId,
  }) async {
    forgetCalls++;
    if (forgetError != null) throw forgetError!;
    forgottenIds = List.of(snapshotIds);
    forgottenBatches.add(List.of(snapshotIds));
    return snapshotIds;
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    Map<String, dynamic>? filter,
    bool dryRun = false,
  }) async {
    filters.add(filter);
    if (dryRun) {
      previewCalls++;
    } else {
      applyCalls++;
      if (forgetError != null) throw forgetError!;
    }
    return {'removed': List<String>.of(removedIds), 'dry_run': dryRun};
  }

  @override
  Future<Map<String, dynamic>> rewriteSnapshot({
    required String snapshotId,
    required List<String> excludePaths,
    required String backupId,
  }) async {
    rewriteCalls++;
    rewrittenPaths = List.of(excludePaths);
    if (rewriteError != null) throw rewriteError!;
    return {'new_snapshot_id': 'copy-of-$snapshotId'};
  }

  @override
  Future<bool> cancelOperation(String kind) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  _FakeFacade(this.repo);

  final _FakeRepo repo;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: repository,
    ffiRepository: repo,
    effectiveRemote: 'local',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final snapshots = [
    SnapshotSummary(
      id: 'snapshot-new',
      time: DateTime(2026, 8, 10, 9),
      paths: const ['/Users/maa/Pictures'],
      hostname: 'MacBook Pro',
    ),
    SnapshotSummary(
      id: 'snapshot-old',
      time: DateTime(2026, 8, 3, 9),
      paths: const ['/Users/maa/Pictures'],
      hostname: 'MacBook Pro',
    ),
  ];
  final group = SnapshotGroup.groupSnapshots(snapshots).first;

  Future<(ProviderContainer, _FakeRepo, AppDatabase)> pump(
    WidgetTester tester, {
    bool pushed = false,
    Size size = const Size(390, 844),
    SnapshotGroup? shown,
    List<Override> more = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final fake = _FakeRepo();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _FakeFacade(fake),
        ),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => snapshots),
        repositoryStatsProvider(_repository).overrideWith(
          (ref) async =>
              const DashboardStats(totalSnapshots: 2, daysSinceLastBackup: 0),
        ),
        ...more,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: pushed
              ? Builder(
                  builder: (context) => Scaffold(
                    key: rootToastAnchorKey,
                    body: Center(
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SnapshotManageScreen(
                              repository: _repository,
                              group: group,
                            ),
                          ),
                        ),
                        child: const Text('Open manage'),
                      ),
                    ),
                  ),
                )
              : SnapshotManageScreen(
                  repository: _repository,
                  group: shown ?? group,
                ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    if (pushed) {
      await tester.tap(find.text('Open manage'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    return (container, fake, database);
  }

  testWidgets('delete acts at once and Undo prevents the forget call', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;
    expect(find.byType(ToneCheckbox), findsNWidgets(2));

    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    expect(find.text('Delete 1'), findsOneWidget);

    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    expect(find.byType(ToneCheckbox), findsNWidgets(1));
    expect(find.text('Versions deleted'), findsOneWidget);
    expect(fake.forgetCalls, 0);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(fake.forgetCalls, 0);
    expect(find.byType(ToneCheckbox), findsNWidgets(2));
  });

  testWidgets('after a delete hides retention until Undo', (tester) async {
    await pump(tester);
    expect(find.text('RETENTION POLICY'), findsOneWidget);

    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();

    expect(find.text('Versions deleted'), findsOneWidget);
    expect(find.text('RETENTION POLICY'), findsNothing);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(find.text('RETENTION POLICY'), findsOneWidget);
  });

  testWidgets('a keep count can not be negative', (tester) async {
    await pump(tester);

    await tester.enterText(find.byType(TextFormField).first, '-3');
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      '3',
    );
  });

  testWidgets('after a delete hides Backup settings in the sidebar', (
    tester,
  ) async {
    await pump(tester, size: const Size(1440, 900));
    expect(find.text('RETENTION POLICY'), findsOneWidget);

    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();

    expect(find.text('RETENTION POLICY'), findsNothing);
    expect(find.text('BACKUP SETTINGS'), findsNothing);
    expect(find.text('BACKUP'), findsOneWidget);
  });

  testWidgets('delete commits the forget after the Undo window expires', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;

    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    expect(find.text('Versions deleted'), findsOneWidget);
    expect(fake.forgetCalls, 0);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.forgetCalls, 1);
    expect(fake.forgottenIds, ['snapshot-new']);
  });

  testWidgets(
    'a delete reaches screens that hold the backup under other rules',
    (tester) async {
      const renamed = RepositoryConfig(
        id: 'local-repository',
        name: 'New name',
        path: '/Users/maa/Backups',
      );
      var loads = 0;
      final container = (await pump(
        tester,
        more: [
          repositorySnapshotsProvider(renamed).overrideWith((ref) async {
            loads++;
            return snapshots;
          }),
        ],
      )).$1;
      final dashboard = container.listen(
        repositorySnapshotsProvider(renamed),
        (_, _) {},
      );
      addTearDown(dashboard.close);
      await tester.pump();
      expect(loads, 1);

      await tester.tap(find.byType(ToneCheckbox).first);
      await tester.pump();
      await tester.tap(find.text('Delete 1'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(loads, 2);
    },
  );

  testWidgets('exclude paths opens an input sheet then a review sheet', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;

    await tester.tap(find.byTooltip('Rewrite (exclude paths)').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Exclude paths'), findsOneWidget);
    expect(
      find.text('One path per line, e.g.: /home/user/.cache /tmp'),
      findsOneWidget,
    );
    final sheetField = find.descendant(
      of: find.byKey(toneSheetKey),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetField, '/tmp\n/cache');
    await tester.tap(find.text('REWRITE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Rewrite this version?'), findsOneWidget);
    expect(
      find.text(
        'Makes a copy of this version without these paths. Delete the '
        'original version to remove them.',
      ),
      findsOneWidget,
    );
    expect(find.text('Excludes'), findsOneWidget);
    expect(find.text('2 paths'), findsOneWidget);

    await tester.tap(find.text('NOT NOW'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(fake.rewriteCalls, 0);

    await tester.tap(find.byTooltip('Rewrite (exclude paths)').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.descendant(
        of: find.byKey(toneSheetKey),
        matching: find.byType(TextField),
      ),
      '/tmp\n/cache',
    );
    await tester.tap(find.text('REWRITE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REWRITE').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(fake.rewriteCalls, 1);
    expect(fake.rewrittenPaths, ['/tmp', '/cache']);
    expect(find.text('Delete the original version?'), findsOneWidget);
    // Nothing deletes the original without an answer.
    await tester.tap(find.text('KEEP BOTH'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(fake.forgetCalls, 0);
    expect(find.byTooltip('Rewrite (exclude paths)'), findsNWidgets(3));
  });

  testWidgets('after a rewrite the original can be deleted at once', (
    tester,
  ) async {
    final fake = (await pump(
      tester,
      shown: SnapshotGroup.groupSnapshots([snapshots.first]).single,
    )).$2;
    await tester.tap(find.byTooltip('Rewrite (exclude paths)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.descendant(
        of: find.byKey(toneSheetKey),
        matching: find.byType(TextField),
      ),
      '/secret',
    );
    await tester.tap(find.text('REWRITE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REWRITE').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('DELETE ORIGINAL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // The copy stays in the list, and Undo works as for every delete.
    expect(find.text('This backup has no versions.'), findsNothing);
    expect(find.byTooltip('Rewrite (exclude paths)'), findsOneWidget);
    expect(find.text('Versions deleted'), findsOneWidget);
    expect(fake.forgetCalls, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.forgottenIds, ['snapshot-new']);
  });

  testWidgets('a path that the version does not have is named', (tester) async {
    final fake = (await pump(tester)).$2;
    fake.rewriteError = const FfiException(
      'Not in this version: /tpm',
      code: 'PATH_NOT_FOUND',
    );
    await tester.tap(find.byTooltip('Rewrite (exclude paths)').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.descendant(
        of: find.byKey(toneSheetKey),
        matching: find.byType(TextField),
      ),
      '/tpm',
    );
    await tester.tap(find.text('REWRITE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REWRITE').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('No copy was made'), findsOneWidget);
    expect(find.text('Not in this version: /tpm'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('retention review sheet and undo toast', (tester) async {
    final fake = (await pump(tester)).$2;

    await tester.enterText(find.byType(TextFormField).first, '1');
    await tester.pump();
    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Remove 2 version(s)?'), findsOneWidget);
    expect(find.text('Versions removed'), findsOneWidget);
    expect(find.text('2 versions'), findsOneWidget);
    expect(fake.previewCalls, 1);
    expect(fake.applyCalls, 0);

    await tester.tap(find.text('NOT NOW'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(fake.applyCalls, 0);

    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REMOVE'));
    await tester.pump();
    expect(find.text('Removed 2 version(s)'), findsOneWidget);
    expect(find.byType(ToneCheckbox), findsNothing);
    expect(fake.applyCalls, 0);
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(fake.applyCalls, 0);
    expect(find.byType(ToneCheckbox), findsNWidgets(2));

    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REMOVE'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.applyCalls, 1);
  });

  testWidgets('a policy covers only the folder and device on screen', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;
    await tester.enterText(find.byType(TextFormField).first, '1');
    await tester.pump();
    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REMOVE'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    const group = {
      'host': 'MacBook Pro',
      'paths': ['/Users/maa/Pictures'],
    };
    // The preview and the run itself.
    expect(fake.filters, [group, group]);
  });

  testWidgets('a policy on a list grouped by host covers its versions only', (
    tester,
  ) async {
    final (_, fake, _) = await pump(
      tester,
      shown: SnapshotGroup.groupSnapshots(
        snapshots,
        groupBy: SnapshotGroupBy.host,
      ).single,
    );
    fake.removedIds = ['snapshot-old'];
    await tester.enterText(find.byType(TextFormField).first, '1');
    await tester.pump();
    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REMOVE'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    const listed = {
      'ids': ['snapshot-new', 'snapshot-old'],
    };
    expect(fake.filters, [listed, listed]);
    // What the policy kept is still on the screen.
    expect(find.byType(ToneCheckbox), findsOneWidget);
  });

  testWidgets('a delete that fails says so and brings the versions back', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;
    fake.forgetError = Exception('boom');
    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.text('The versions could not be deleted. Try again.'),
      findsOneWidget,
    );
    expect(find.byType(ToneCheckbox), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('leaving the screen during the window still deletes', (
    tester,
  ) async {
    final fake = (await pump(tester, pushed: true)).$2;
    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    expect(find.text('Versions deleted'), findsOneWidget);
    expect(fake.forgetCalls, 0);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.forgetCalls, 1);
    expect(fake.forgottenIds, ['snapshot-new']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a delete that fails after leaving the screen says so', (
    tester,
  ) async {
    final fake = (await pump(tester, pushed: true)).$2;
    fake.forgetError = Exception('boom');
    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(fake.forgetCalls, 1);
    expect(
      find.text('The versions could not be deleted. Try again.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a policy that fails after leaving the screen says so', (
    tester,
  ) async {
    final fake = (await pump(tester, pushed: true)).$2;
    fake.forgetError = Exception('boom');
    await tester.enterText(find.byType(TextFormField).first, '1');
    await tester.pump();
    await tester.tap(find.text('APPLY POLICY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('REMOVE'));
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(fake.applyCalls, 1);
    expect(
      find.text('The versions could not be deleted. Try again.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a second delete replaces the toast and commits the first', (
    tester,
  ) async {
    final fake = (await pump(tester)).$2;
    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    expect(find.byType(ToneCheckbox), findsNWidgets(1));

    await tester.tap(find.byType(ToneCheckbox).first);
    await tester.pump();
    await tester.tap(find.text('Delete 1'));
    await tester.pump();
    expect(find.byType(ToneCheckbox), findsNothing);
    // A newer toast replaces the first and commits its pending delete.
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.forgetCalls, 1);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.forgetCalls, 2);
    expect(fake.forgottenBatches.expand((ids) => ids).toList()..sort(), [
      'snapshot-new',
      'snapshot-old',
    ]);
  });
}
