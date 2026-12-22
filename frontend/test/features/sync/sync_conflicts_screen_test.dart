import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_conflicts.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_conflict.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/sync/presentation/sync_conflicts_screen.dart';

import '../../support/text_fit.dart';

final _epoch = DateTime.utc(2026, 12, 1);

SyncPair _pair(String id, String name) => SyncPair(
  id: id,
  repositoryId: 'repo-1',
  name: name,
  createdAt: _epoch,
  updatedAt: _epoch,
);

SyncConflict _conflict(String id, String pairId, String path) => SyncConflict(
  id: id,
  pairId: pairId,
  runId: 'run-$pairId',
  path: path,
  localMetaJson: '{"side":"local"}',
);

/// In-memory pair store: [resolveConflict] updates the same rows that
/// [conflicts] returns, as the database does.
class _FakePairs implements SyncPairService {
  _FakePairs(this.pairs, this.byPair);

  final List<SyncPair> pairs;
  final Map<String, List<SyncConflict>> byPair;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<SyncPair>> all() async => pairs;

  @override
  Future<List<SyncConflict>> conflicts(String pairId) async =>
      byPair[pairId] ?? const [];

  @override
  Future<void> resolveConflict(String conflictId, String resolution) async {
    for (final rows in byPair.values) {
      for (var i = 0; i < rows.length; i++) {
        if (rows[i].id == conflictId) {
          rows[i] = rows[i].copyWith(resolution: resolution);
        }
      }
    }
  }
}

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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  Future<ProviderContainer> pumpScreen(
    WidgetTester tester,
    _FakePairs pairs,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 844);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [syncPairServiceProvider.overrideWithValue(pairs)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: _theme(), home: const SyncConflictsScreen()),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('conflicts from two pairs show in two sections', (tester) async {
    final pairs = _FakePairs(
      [_pair('p1', 'Photos'), _pair('p2', 'Documents')],
      {
        'p1': [_conflict('c1', 'p1', 'a.jpg')],
        'p2': [_conflict('c2', 'p2', 'b.txt')],
      },
    );
    await pumpScreen(tester, pairs);
    await _waitFor(tester, () => find.text('DOCUMENTS').evaluate().isNotEmpty);
    expect(find.text('PHOTOS'), findsOneWidget);
    expect(find.text('a.jpg'), findsOneWidget);
    expect(find.text('b.txt'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('dismissing a conflict updates the list and the count', (
    tester,
  ) async {
    final pairs = _FakePairs(
      [_pair('p1', 'Photos'), _pair('p2', 'Documents')],
      {
        'p1': [_conflict('c1', 'p1', 'a.jpg')],
        'p2': [_conflict('c2', 'p2', 'b.txt')],
      },
    );
    final container = await pumpScreen(tester, pairs);
    await _waitFor(tester, () => find.text('a.jpg').evaluate().isNotEmpty);

    await tester.tap(find.byTooltip('Resolve conflict').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    await _waitFor(tester, () => find.text('a.jpg').evaluate().isEmpty);
    expect(find.text('b.txt'), findsOneWidget);
    expect(await container.read(totalSyncConflictCountProvider.future), 1);
    // The pair page reads the same provider, so it sees the dismissal too.
    final pairRows = await container.read(pairConflictsProvider('p1').future);
    expect(pairRows.single.resolution, 'dismissed');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no open conflicts shows the empty state', (tester) async {
    await pumpScreen(tester, _FakePairs([_pair('p1', 'Photos')], const {}));
    await _waitFor(
      tester,
      () => find.text('No conflicts waiting').evaluate().isNotEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
