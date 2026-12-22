import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/account/application/workspace_admin_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/application/files_clock.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/backup_versions_service.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/backup_versions.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/domain/transfer_job.dart';
import 'package:syncter/src/features/files/presentation/backup_copy_out.dart';
import 'package:syncter/src/features/files/presentation/backup_time_strip.dart';
import 'package:syncter/src/features/files/presentation/backup_version_flows.dart';
import 'package:syncter/src/features/files/presentation/folder_entries_view.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';

import 'files_test_support.dart';

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

final _repository = RepositoryConfig(
  id: 'backup-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
);

final _snapshots = [
  SnapshotSummary(id: 'c3d4', time: DateTime.utc(2026, 12, 12, 9)),
  SnapshotSummary(id: 'b2c3', time: DateTime.utc(2026, 11, 28, 9)),
  SnapshotSummary(id: 'a1b2', time: DateTime.utc(2026, 11, 2, 9)),
];

const _token = 'tok0123456789abc';

FolderPath _taxes(String snapshot) => FolderPath([
  FolderRef(id: 'snap:$_token/$snapshot/', title: 'MacBook Pro'),
  FolderRef(id: 'snap:$_token/$snapshot/Documents', title: 'Documents'),
]);

/// The Find all versions answer for return-2025.pdf: newest first.
Map<String, dynamic> _versionJson(String snapshot, String time, int size) => {
  'snapshot': snapshot,
  'time': time,
  'id': 'snap:$_token/$snapshot/Documents/return-2025.pdf',
  'is_folder': false,
  'size': size,
  'modified': time,
};

Map<String, dynamic> _ok(Object data) => okEnvelope(data);

/// The test's "now": every date in these tests is read against it.
final _today = DateTime(2026, 12, 22, 10);

/// The engine's answer for a backup item that is live on this device: the
/// file return-2025.pdf in the Documents place, changed at 09:41 today.
final Map<String, FakeHandler> _liveHit = {
  'liveItem': (_) => _ok({
    'id': 'local:documents/return-2025.pdf',
    'exists': true,
    'is_folder': false,
    'size': 1200000,
    'modified': DateTime(2026, 12, 22, 9, 41).toUtc().toIso8601String(),
  }),
};

FakeEngine _engine({Map<String, FakeHandler> more = const {}}) => FakeEngine({
  'backupToken': (_) => _ok({'token': _token}),
  'liveItem': (_) => _ok({'exists': false}),
  'listStart': (_) => _ok({'listing_id': 'listing-1'}),
  'listNext': (_) => _ok({
    'items': [
      {
        'id': 'snap:$_token/a1b2/Documents/return-2025.pdf',
        'name': 'return-2025.pdf',
        'path': 'Documents/return-2025.pdf',
        'is_folder': false,
        'size': 1200000,
        'modified': '2026-11-02T09:00:00Z',
      },
      {
        'id': 'snap:$_token/a1b2/Documents/old-receipts.zip',
        'name': 'old-receipts.zip',
        'path': 'Documents/old-receipts.zip',
        'is_folder': false,
        'size': 40000000,
        'modified': '2026-11-02T09:00:00Z',
        'deleted_since': true,
      },
    ],
    'done': true,
  }),
  'listCancel': (_) => _ok({}),
  'versions': (_) => _ok({
    'versions': [
      _versionJson('c3d4', '2026-12-12T09:00:00Z', 1200000),
      _versionJson('b2c3', '2026-11-28T09:00:00Z', 1100000),
      _versionJson('a1b2', '2026-11-02T09:00:00Z', 900000),
    ],
  }),
  'versionsCancel': (_) => _ok({'cancelled': 1}),
  'versionsProgress': (_) => _ok({'active': false, 'scanned': 0, 'total': 0}),
  'transfersAddRestore': (_) => _ok({
    'job': jobJson('job-1', kind: 'restore', source: 'snap:$_token/a1b2/'),
  }),
  ...more,
});

/// Engine account answers: approval is required with one approver, or not.
Map<String, dynamic> _accountCall(
  String export,
  Map<String, dynamic> input, {
  required bool required,
}) {
  if (export == 'AccountRestoreApprovers') {
    return _ok({
      'required': required,
      'approvers': required
          ? [
              {'userId': 'u-1', 'email': 'approver@example.test'},
            ]
          : <Object>[],
    });
  }
  return _ok({});
}

/// Leaves the approval screen without asking, which the app counts as denied.
Future<void> _declineApproval(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await _settle(tester);
}

/// Overrides that every backup test needs.
List<Override> _overrides(
  FakeEngine engine, {
  String workspaceId = '',
  bool approvalRequired = false,
  List<PlaceSection> places = const [],
  BackupVersionsService? versions,
  DateTime? now,
}) => [
  filesClockProvider.overrideWithValue(() => now ?? _today),
  filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
  placeSectionsProvider.overrideWith((ref) async => places),
  locationsServiceProvider.overrideWithValue(LocationsService(engine.invoke)),
  transfersServiceProvider.overrideWithValue(TransfersService(engine.invoke)),
  backupVersionsServiceProvider.overrideWithValue(
    versions ?? BackupVersionsService(engine.invoke),
  ),
  backupsByTokenProvider.overrideWith((ref) async => {_token: _repository}),
  backupTimelineProvider.overrideWith(
    (ref, token) async =>
        BackupTimeline(repository: _repository, snapshots: _snapshots),
  ),
  backupWorkspaceIdProvider.overrideWith((ref, backupId) async => workspaceId),
  engineAccountProvider.overrideWith(
    (ref) => EngineAccount(
      serverUrl: () async => 'https://server.test',
      platform: 'macos',
      call: (export, input) async =>
          _accountCall(export, input, required: approvalRequired),
    ),
  ),
];

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required List<Override> overrides,
  required Size size,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: home,
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester, {int frames = 14}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A host with one button that runs [action] with the test's context.
class _Host extends ConsumerWidget {
  const _Host({required this.label, required this.action});

  final String label;
  final Future<void> Function(BuildContext context, WidgetRef ref) action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => action(context, ref),
          child: Text(label),
        ),
      ),
    );
  }
}

void main() {
  group('backup version helpers', () {
    test('a snapshot Location splits into its token and snapshot', () {
      final parts = snapshotParts('snap:$_token/c3d4/Documents/a.pdf');
      expect(parts?.token, _token);
      expect(parts?.snapshot, 'c3d4');
      expect(snapshotParts('local:home/'), isNull);
      expect(snapshotRootId(_token, 'c3d4'), 'snap:$_token/c3d4/');
    });

    test('moving a folder to another version keeps its crumbs', () {
      final moved = pathAtSnapshot(_taxes('c3d4'), 'a1b2');
      expect(moved.crumbs.map((c) => c.id), [
        'snap:$_token/a1b2/',
        'snap:$_token/a1b2/Documents',
      ]);
      expect(moved.current.title, 'Documents');
    });

    test('a short snapshot ID finds the snapshot it starts', () {
      expect(snapshotIndex(_snapshots, 'b2c3'), 1);
      expect(snapshotIndex(_snapshots, 'b2'), 1);
      expect(snapshotIndex(_snapshots, 'zzzz'), -1);
    });

    test('the oldest version reads First seen, the others Changed', () {
      expect(versionStatus(0, 3), 'Changed');
      expect(versionStatus(2, 3), 'First seen');
    });

    test('restore choices send the engine words', () {
      expect(RestoreChoice.next.wire, 'next');
      expect(RestoreChoice.folder.wire, 'folder');
      expect(RestoreChoice.replace.wire, 'replace');
    });

    test('a backup item is read-only and offers versions and restore', () {
      final location = FileLocation(
        id: 'snap:$_token/c3d4/',
        kind: 'snap',
        backend: 'local',
        capabilities: LocationCapabilities.fromJson(const {'read': true}),
      );
      expect(entryActions(location, isFolder: false), [
        FileAction.copyTo,
        FileAction.findVersions,
        FileAction.restore,
      ]);
    });

    test('deleted-since and version JSON parse', () {
      final entry = FileEntry.fromJson(
        entryJson('old.zip')..['deleted_since'] = true,
      );
      expect(entry.deletedSince, isTrue);
      final version = BackupVersion.fromJson(
        _versionJson('c3d4', '2026-12-12T09:00:00Z', 5),
      );
      expect(version.snapshot, 'c3d4');
      expect(version.size, 5);
    });
  });

  group('engine calls', () {
    test('versions, cancel and progress use the engine names', () async {
      final engine = _engine(
        more: {
          'versionsProgress': (_) =>
              _ok({'active': true, 'scanned': 2, 'total': 5}),
        },
      );
      final service = BackupVersionsService(engine.invoke);
      final versions = await service.versions(
        id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
        requestId: 'scan-1',
      );
      expect(versions.map((v) => v.snapshot), ['c3d4', 'b2c3', 'a1b2']);
      expect(jsonDecode(engine.callsTo('versions').single.payload), {
        'id': 'snap:$_token/c3d4/Documents/return-2025.pdf',
        'request_id': 'scan-1',
      });
      await service.cancel('scan-1');
      expect(engine.callsTo('versionsCancel').single.payload, 'scan-1');
      final progress = await service.progress();
      expect(progress.active, isTrue);
      expect(progress.scanned, 2);
      expect(progress.total, 5);
    });

    test('the backup token comes from its repository ID', () async {
      final engine = _engine();
      final token = await BackupVersionsService(engine.invoke)
          .backupToken('backup-1');
      expect(token, _token);
      expect(jsonDecode(engine.callsTo('backupToken').single.payload), {
        'backup': 'backup-1',
      });
    });

    test(
      'restore sends next without current, replace with it, and a folder',
      () async {
        final engine = _engine();
        final transfers = TransfersService(engine.invoke);
        final job = await transfers.addRestore(
          id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
          dest: 'local:documents/',
          choice: RestoreChoice.next,
        );
        expect(job.kind, TransferKind.restore);
        await transfers.addRestore(
          id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
          dest: 'local:documents/',
          choice: RestoreChoice.replace,
          current: 'local:documents/return-2025.pdf',
        );
        await transfers.addRestore(
          id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
          dest: 'conn:s3/Taxes',
          choice: RestoreChoice.folder,
        );
        final sent = [
          for (final call in engine.callsTo('transfersAddRestore'))
            jsonDecode(call.payload) as Map<String, dynamic>,
        ];
        expect(sent[0], {
          'id': 'snap:$_token/a1b2/Documents/return-2025.pdf',
          'dest': 'local:documents/',
          'choice': 'next',
        });
        expect(sent[1]['choice'], 'replace');
        expect(sent[1]['current'], 'local:documents/return-2025.pdf');
        expect(sent[2]['choice'], 'folder');
        expect(sent[2]['dest'], 'conn:s3/Taxes');
        expect(sent[2].containsKey('current'), isFalse);
      },
    );
  });

  group('time strip', () {
    testWidgets('phone arrows move to the older and newer version (360)', (
      tester,
    ) async {
      final picked = <String>[];
      await _pump(
        tester,
        Scaffold(
          body: BackupTimeStrip(
            snapshots: _snapshots,
            selected: 0,
            compact: true,
            onSelect: (s) => picked.add(s.id),
          ),
        ),
        overrides: const [],
        size: const Size(360, 640),
      );
      expect(find.textContaining('Dec 12'), findsOneWidget);
      await tester.tap(find.byTooltip('Older version'));
      await _settle(tester, frames: 2);
      expect(picked, ['b2c3']);
    });

    testWidgets('desktop tick tap selects that version (1280)', (tester) async {
      final picked = <String>[];
      await _pump(
        tester,
        Scaffold(
          body: BackupTimeStrip(
            snapshots: _snapshots,
            selected: 0,
            compact: false,
            onSelect: (s) => picked.add(s.id),
          ),
        ),
        overrides: const [],
        size: const Size(1280, 800),
      );
      expect(
        find.textContaining('Read-only. Showing the backup from'),
        findsOneWidget,
      );
      // The tick area is the strip's gesture box; the oldest tick is on the left.
      final area = tester.getRect(
        find.descendant(
          of: find.byType(BackupTimeStrip),
          matching: find.byType(GestureDetector),
        ),
      );
      await tester.tapAt(Offset(area.left + 8, area.center.dy));
      await _settle(tester, frames: 2);
      expect(picked, ['a1b2']);
    });
  });

  group('backup folder in Files', () {
    testWidgets('deleted-since items grey and show the status (360 and 1280)', (
      tester,
    ) async {
      for (final size in const [Size(360, 640), Size(1280, 800)]) {
        final engine = _engine();
        await _pump(
          tester,
          Scaffold(
            body: FolderEntriesView(
              path: _taxes('a1b2'),
              desktop: size.width > 760,
              onOpenFolder: (_) {},
            ),
          ),
          overrides: _overrides(engine),
          size: size,
        );
        expect(find.text('Not in the latest backup'), findsOneWidget);
        expect(find.text('return-2025.pdf'), findsOneWidget);
        final zip = tester.widget<Text>(find.text('old-receipts.zip'));
        expect(zip.style?.fontStyle, FontStyle.italic);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('moving the strip opens the same folder at that version', (
      tester,
    ) async {
      final opened = <FolderPath>[];
      final engine = _engine();
      await _pump(
        tester,
        Scaffold(
          body: FolderEntriesView(
            path: _taxes('c3d4'),
            desktop: false,
            onOpenFolder: opened.add,
          ),
        ),
        overrides: _overrides(engine),
        size: const Size(360, 640),
      );
      await tester.tap(find.byTooltip('Older version'));
      await _settle(tester, frames: 2);
      expect(opened, hasLength(1));
      expect(opened.single.current.id, 'snap:$_token/b2c3/Documents');
      expect(opened.single.crumbs.first.id, 'snap:$_token/b2c3/');
    });
  });

  group('Find all versions', () {
    testWidgets('a live item adds its row with time and size (1280)', (
      tester,
    ) async {
      final engine = _engine(more: _liveHit);
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showFindVersions(
            context,
            ref,
            entry: FileEntry(
              id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: 'Documents/return-2025.pdf',
              isFolder: false,
              size: 1200000,
            ),
            repository: _repository,
            parent: _taxes('c3d4'),
            onOpenFolder: (_) {},
            desktop: true,
          ),
        ),
        overrides: _overrides(engine),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      expect(find.textContaining('Today, '), findsOneWidget);
      expect(find.text('1.2 MB · Current'), findsOneWidget);
      expect(find.text('PREVIEW'), findsNWidgets(4));
      expect(find.text('BROWSE THIS VERSION'), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('lists newest first and shows the status (1280)', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showFindVersions(
            context,
            ref,
            entry: FileEntry(
              id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: 'Documents/return-2025.pdf',
              isFolder: false,
              size: 1200000,
            ),
            repository: _repository,
            parent: _taxes('c3d4'),
            onOpenFolder: (_) {},
            desktop: true,
          ),
        ),
        overrides: _overrides(engine),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      expect(find.text('BROWSE THIS VERSION'), findsNWidgets(3));
      expect(find.text('PREVIEW'), findsNWidgets(3));
      expect(find.textContaining('· Changed'), findsNWidgets(2));
      expect(find.textContaining('· First seen'), findsOneWidget);
      final first = tester.getTopLeft(find.textContaining('12 Dec')).dy;
      final last = tester.getTopLeft(find.textContaining('2 Nov')).dy;
      expect(first, lessThan(last));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows progress and stops the scan', (tester) async {
      final scan = Completer<Map<String, dynamic>>();
      final engine = _engine(
        more: {
          'versionsProgress': (_) =>
              _ok({'active': true, 'scanned': 2, 'total': 5}),
        },
      );
      // The scan waits until Stop cancels it.
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showFindVersions(
            context,
            ref,
            entry: FileEntry(
              id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: '',
              isFolder: false,
              size: 1,
            ),
            repository: _repository,
            parent: _taxes('c3d4'),
            onOpenFolder: (_) {},
            desktop: true,
          ),
        ),
        overrides: _overrides(
          engine,
          versions: BackupVersionsService((method, payload) async {
            engine.calls.add(FakeCall(method, payload));
            if (method == 'versions') return scan.future;
            if (method == 'versionsCancel') {
              scan.complete(failEnvelope('CANCELLED'));
              return okEnvelope({'cancelled': 1});
            }
            return engine.invoke(method, payload);
          }),
        ),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('open'));
      await _settle(tester, frames: 8);
      expect(find.text('Scanning versions · 2 of 5'), findsOneWidget);

      await tester.tap(find.text('STOP'));
      await _settle(tester);
      expect(find.text('Scan stopped.'), findsOneWidget);
      final scanRequest = jsonDecode(
        engine.callsTo('versions').single.payload,
      )['request_id'];
      expect(engine.callsTo('versionsCancel').single.payload, scanRequest);
    });

    testWidgets('a phone version opens its actions as a sheet (360)', (
      tester,
    ) async {
      final opened = <FolderPath>[];
      final engine = _engine();
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showFindVersions(
            context,
            ref,
            entry: FileEntry(
              id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: '',
              isFolder: false,
              size: 1,
            ),
            repository: _repository,
            parent: _taxes('c3d4'),
            onOpenFolder: opened.add,
            desktop: false,
          ),
        ),
        overrides: _overrides(engine),
        size: const Size(360, 640),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      expect(find.text('PREVIEW'), findsNothing);
      await tester.tap(find.textContaining('· Changed').first);
      await _settle(tester);
      expect(find.text('Browse this version'), findsOneWidget);
      expect(find.text('Restore'), findsOneWidget);
      await tester.tap(find.text('Browse this version'));
      await _settle(tester, frames: 2);
      expect(opened.single.current.id, 'snap:$_token/c3d4/Documents');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Browse this version opens the folder at that date', (
      tester,
    ) async {
      final opened = <FolderPath>[];
      final engine = _engine();
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showFindVersions(
            context,
            ref,
            entry: FileEntry(
              id: 'snap:$_token/c3d4/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: '',
              isFolder: false,
              size: 1,
            ),
            repository: _repository,
            parent: _taxes('c3d4'),
            onOpenFolder: opened.add,
            desktop: true,
          ),
        ),
        overrides: _overrides(engine),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
      await tester.tap(find.text('BROWSE THIS VERSION').at(1));
      await _settle(tester, frames: 2);
      expect(opened.single.current.id, 'snap:$_token/b2c3/Documents');
    });
  });

  group('restore dialog', () {
    Future<void> openRestore(
      WidgetTester tester, {
      required FakeEngine engine,
      String workspaceId = '',
      bool approvalRequired = false,
      DateTime? versionTime,
      DateTime? now,
      List<PlaceSection> places = const [],
    }) async {
      await _pump(
        tester,
        _Host(
          label: 'open',
          action: (context, ref) => showRestoreVersionDialog(
            context,
            ref,
            repository: _repository,
            entry: FileEntry(
              id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
              name: 'return-2025.pdf',
              path: '',
              isFolder: false,
              size: 1,
            ),
            versionTime: versionTime ?? DateTime.utc(2026, 11, 2, 9),
          ),
        ),
        overrides: _overrides(
          engine,
          workspaceId: workspaceId,
          approvalRequired: approvalRequired,
          places: places,
          now: now,
        ),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
    }

    testWidgets('without a live item only a folder can be restored', (
      tester,
    ) async {
      final engine = _engine();
      await openRestore(tester, engine: engine);
      await tester.tap(find.text('Next to the current file'));
      await _settle(tester);
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      expect(engine.callsTo('transfersAddRestore'), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the saved name takes its year from the clock (2027)', (
      tester,
    ) async {
      final engine = _engine(more: _liveHit);
      await openRestore(tester, engine: engine, now: DateTime(2027, 1, 5, 10));
      expect(
        find.text(
          'Saved as “return-2025 (2 Nov 2026).pdf”. Nothing overwritten.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a version from an earlier year names the year in the copy', (
      tester,
    ) async {
      final engine = _engine(more: _liveHit);
      await openRestore(
        tester,
        engine: engine,
        versionTime: DateTime.utc(2025, 11, 28, 9),
      );
      expect(
        find.text(
          'Saved as “return-2025 (28 Nov 2025).pdf”. Nothing overwritten.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('next to the current file is the default and sends next', (
      tester,
    ) async {
      final engine = _engine(more: _liveHit);
      await openRestore(tester, engine: engine);
      expect(
        find.text('Saved as “return-2025 (2 Nov).pdf”. Nothing overwritten.'),
        findsOneWidget,
      );
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      final sent = jsonDecode(
        engine.callsTo('transfersAddRestore').single.payload,
      );
      expect(sent, {
        'id': 'snap:$_token/a1b2/Documents/return-2025.pdf',
        'dest': 'local:documents/',
        'choice': 'next',
      });
      expect(find.text('Restore added to Transfers'), findsOneWidget);
    });

    testWidgets('replace sends the live file as current', (tester) async {
      final engine = _engine(more: _liveHit);
      await openRestore(tester, engine: engine);
      await tester.tap(find.text('Replace the current file'));
      await _settle(tester, frames: 2);
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      final sent = jsonDecode(
        engine.callsTo('transfersAddRestore').single.payload,
      );
      expect(sent['choice'], 'replace');
      expect(sent['dest'], 'local:documents/');
      expect(sent['current'], 'local:documents/return-2025.pdf');
    });

    testWidgets('choose a folder sends the picked destination', (tester) async {
      final engine = _engine(
        more: {
          'listStart': (_) => _ok({'listing_id': 'listing-2'}),
          'listNext': (_) => _ok({
            'items': [entryJson('Taxes', folder: true, parent: 'conn:s3/')],
            'done': true,
          }),
        },
      );
      await openRestore(
        tester,
        engine: engine,
        places: groupPlaces({
          PlaceGroup.connections: [
            PlaceItem(
              key: 'conn:s3/',
              title: 'Work S3',
              target: FolderTarget(
                FolderPath([FolderRef(id: 'conn:s3/', title: 'Work S3')]),
              ),
            ),
          ],
        }),
      );
      // Without a known live folder, next and replace stay off.
      await tester.tap(find.text('Choose a folder…'));
      await _settle(tester);
      await tester.tap(find.text('Work S3'));
      await _settle(tester);
      await tester.tap(find.text('CHOOSE THIS FOLDER'));
      await _settle(tester);
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      final sent = jsonDecode(
        engine.callsTo('transfersAddRestore').single.payload,
      );
      expect(sent['choice'], 'folder');
      expect(sent['dest'], 'conn:s3/');
      expect(sent.containsKey('current'), isFalse);
    });

    testWidgets('a workspace backup asks before a restore; denial stops it', (
      tester,
    ) async {
      final engine = _engine(more: _liveHit);
      await openRestore(
        tester,
        engine: engine,
        workspaceId: 'ws-1',
        approvalRequired: true,
      );
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      expect(find.byType(RestoreApprovalScreen), findsOneWidget);
      await _declineApproval(tester);
      expect(engine.callsTo('transfersAddRestore'), isEmpty);
    });

    testWidgets('a personal backup never asks for approval', (tester) async {
      final engine = _engine(more: _liveHit);
      await openRestore(tester, engine: engine, approvalRequired: true);
      await tester.tap(find.text('RESTORE'));
      await _settle(tester);
      expect(find.byType(RestoreApprovalScreen), findsNothing);
      expect(engine.callsTo('transfersAddRestore'), hasLength(1));
    });
  });

  group('copy out approval', () {
    testWidgets('a workspace backup asks, and a denied request stops it', (
      tester,
    ) async {
      final engine = _engine();
      var allowed = true;
      await _pump(
        tester,
        _Host(
          label: 'copy',
          action: (context, ref) async {
            allowed = await approveCopyOut(
              context,
              ref,
              entries: [
                FileEntry(
                  id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
                  name: 'return-2025.pdf',
                  path: '',
                  isFolder: false,
                  size: 1,
                ),
              ],
            );
          },
        ),
        overrides: _overrides(
          engine,
          workspaceId: 'ws-1',
          approvalRequired: true,
        ),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('copy'));
      await _settle(tester);
      expect(find.byType(RestoreApprovalScreen), findsOneWidget);
      expect(
        find.text('Ask an admin to approve copying these items out.'),
        findsOneWidget,
      );
      await _declineApproval(tester);
      expect(allowed, isFalse);
    });

    testWidgets('a personal backup never asks', (tester) async {
      final engine = _engine();
      var allowed = false;
      await _pump(
        tester,
        _Host(
          label: 'copy',
          action: (context, ref) async {
            allowed = await approveCopyOut(
              context,
              ref,
              entries: [
                FileEntry(
                  id: 'snap:$_token/a1b2/Documents/return-2025.pdf',
                  name: 'return-2025.pdf',
                  path: '',
                  isFolder: false,
                  size: 1,
                ),
              ],
            );
          },
        ),
        overrides: _overrides(engine, approvalRequired: true),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('copy'));
      await _settle(tester);
      expect(allowed, isTrue);
      expect(find.byType(RestoreApprovalScreen), findsNothing);
    });
  });
}
