import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_hold_button.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/presentation/clash_prompt.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/files_action_sheets.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';
import 'package:syncter/src/features/files/presentation/transfers_view.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';

import '../../support/fake_storage_access.dart';
import 'files_test_support.dart';

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

final _home = FolderPath([FolderRef(id: 'local:home', title: 'Home')]);
final _s3 = FolderPath([FolderRef(id: 'conn:s3', title: 'Work S3')]);

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.thisDevice: [
    PlaceItem(key: 'local:home', title: 'Home', target: FolderTarget(_home)),
  ],
  PlaceGroup.connections: [
    PlaceItem(key: 'conn:s3', title: 'Work S3', target: FolderTarget(_s3)),
  ],
});

/// Pumps [home] with the engine fake and fixed places. Animations are
/// given time to finish; loaders never settle, so pumpAndSettle is not used.
Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required FakeEngine engine,
  required Size size,
  List<PlaceSection> places = const [],
  List<Override> overrides = const [],
  FakeStorageAccess? storage,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
        placeSectionsProvider.overrideWith((ref) async => places),
        locationsServiceProvider.overrideWithValue(_locationsFrom(engine)),
        fileActionsServiceProvider.overrideWithValue(
          FileActionsService(engine.invoke),
        ),
        transfersServiceProvider.overrideWithValue(
          TransfersService(engine.invoke),
        ),
        folderPickerProvider.overrideWithValue(
          () async => '/Users/me/Projects',
        ),
        storageAccessServiceProvider.overrideWithValue(
          storage ?? FakeStorageAccess(allowed: true),
        ),
        ...overrides,
      ],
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

Future<void> _settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

LocationsService _locationsFrom(FakeEngine engine) =>
    LocationsService(engine.invoke);

/// Answers for the places and entries the tests open.
FakeEngine _engine({Map<String, FakeHandler> more = const {}}) => FakeEngine({
  'list': (_) => okEnvelope({
    'locations': [locationJson('local:home', capabilities: localCaps)],
  }),
  'resolve': (payload) {
    final id = jsonDecode(payload)['id'] as String;
    return switch (id) {
      'local:home' => okEnvelope(
        locationJson('local:home', capabilities: localCaps),
      ),
      'local:home/notes.md' => okEnvelope(
        locationJson('local:home/notes.md', capabilities: localCaps),
      ),
      'conn:s3' => okEnvelope(
        locationJson(
          'conn:s3',
          kind: 'conn',
          backend: 's3',
          capabilities: plainS3Caps,
        ),
      ),
      'other:ro/notes.md' => okEnvelope(
        locationJson(
          'other:ro/notes.md',
          kind: 'conn',
          backend: 'other',
          capabilities: readOnlyCaps,
        ),
      ),
      'conn:s3/brief.pdf' => okEnvelope(
        locationJson(
          'conn:s3/brief.pdf',
          kind: 'conn',
          backend: 's3',
          capabilities: plainS3Caps,
        ),
      ),
      _ => failEnvelope('UNKNOWN_LOCATION'),
    };
  },
  'listStart': (_) => okEnvelope({
    'listing_id': 'l0123456789abcdef',
    'listed_at': '2026-12-20T00:00:00Z',
    'cached': false,
  }),
  'listNext': (_) => okEnvelope({
    'items': [
      entryJson('notes.md', size: 6000, modified: '2026-12-20T00:00:00Z'),
    ],
    'done': true,
  }),
  'addLocal': (_) =>
      okEnvelope(locationJson('local:fabc0123456789', capabilities: localCaps)),
  'newFolder': (_) => okEnvelope({
    'id': 'conn:s3/Trip',
    'name': 'Trip',
    'path': 'Trip',
    'is_folder': true,
  }),
  ...more,
});

Map<String, dynamic> _job(
  String id, {
  String kind = 'copy',
  String state = 'running',
  String source = 'local:home/demo.mp4',
  int bytesDone = 0,
  int bytesTotal = 0,
  Map<String, dynamic>? clash,
  String errorMessage = '',
}) => jobJson(
  id,
  kind: kind,
  state: state,
  source: source,
  bytesDone: bytesDone,
  bytesTotal: bytesTotal,
  clash: clash,
  errorMessage: errorMessage,
);

void main() {
  for (final (name, provider) in [
    ('Add a folder', folderPickerProvider),
    ('Download', downloadFolderPickerProvider),
  ]) {
    test('$name on an iPhone keeps access to the picked folder', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const channel = MethodChannel('org.syncter/folder_access');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'pickFolder'
            ? {'path': '/private/Projects', 'bookmark': 'kept'}
            : null,
      );
      final database = AppDatabase.test(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
        container.dispose();
        await database.close();
      });

      expect(await container.read(provider)(), '/private/Projects');
      final row = await database.select(database.appPreferences).getSingle();
      expect(row.key, 'folder_bookmark:/private/Projects');
      expect(row.value, 'kept');
    });
  }

  group('Add folder', () {
    testWidgets('desktop first run adds a folder through the picker', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        const DesktopFilesView(),
        engine: engine,
        size: const Size(1280, 800),
      );

      expect(find.text('Add a folder on this device'), findsOneWidget);
      await tester.tap(find.text('Add folder'));
      await _settle(tester);

      expect(jsonDecode(engine.callsTo('addLocal').single.payload), {
        'path': '/Users/me/Projects',
      });
    });

    testWidgets('a phone without file access is asked before the picker', (
      tester,
    ) async {
      final engine = _engine();
      final storage = FakeStorageAccess();
      await _pump(
        tester,
        const DesktopFilesView(),
        engine: engine,
        size: const Size(1280, 800),
        storage: storage,
      );

      await tester.tap(find.text('Add folder'));
      await _settle(tester);
      expect(storage.requests, 1);
      expect(engine.callsTo('addLocal'), isEmpty);
      expect(find.textContaining('Allow file access'), findsOneWidget);

      storage.grants = true;
      await tester.tap(find.text('Add folder'));
      await _settle(tester);
      expect(engine.callsTo('addLocal'), hasLength(1));
    });

    for (final (picked, opens) in [
      ('/Users/me/Documents/', true),
      ('/Users/me/Projects', false),
    ]) {
      testWidgets('a closed folder asks for itself and '
          '${opens ? 'opens' : 'adds the other one that was picked'}', (
        tester,
      ) async {
        final engine = _engine();
        final asked = <String>[];
        await _pump(
          tester,
          const DesktopFilesView(),
          engine: engine,
          size: const Size(1280, 800),
          places: groupPlaces({
            PlaceGroup.thisDevice: [
              const PlaceItem(
                key: 'local:documents',
                title: 'Documents',
                subtitle: 'Choose this folder to open it here',
                target: ClosedTarget('/Users/me/Documents'),
              ),
            ],
          }),
          overrides: [
            closedFolderPickerProvider.overrideWithValue((root) async {
              asked.add(root);
              return picked;
            }),
          ],
        );
        expect(find.text('Choose this folder to open it here'), findsOneWidget);
        await tester.tap(find.text('Documents').first);
        await _settle(tester);

        expect(asked, ['/Users/me/Documents']);
        expect(engine.callsTo('addLocal'), hasLength(opens ? 0 : 1));
        expect([
          for (final call in engine.callsTo('listStart'))
            jsonDecode(call.payload)['id'],
        ], opens ? ['local:documents'] : isEmpty);
        // A transfer that waited for this folder goes on now.
        expect(engine.callsTo('transfersStart'), isNotEmpty);
      });
    }

    testWidgets('phone first run offers Add a folder and Add a connection', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        const PhoneFilesView(),
        engine: engine,
        size: const Size(390, 844),
      );

      expect(find.text('No places yet'), findsNothing);
      expect(find.text('Add a folder'), findsOneWidget);
      expect(find.text('Add a connection'), findsOneWidget);
      expect(find.text('Transfers'), findsOneWidget);
      expect(find.text('Nothing running'), findsOneWidget);

      await tester.tap(find.text('Add a folder'));
      await _settle(tester);

      expect(engine.callsTo('addLocal'), hasLength(1));
    });
  });

  group('New folder and rename on a phone folder', () {
    testWidgets('New folder asks for a name and creates the folder', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        PhoneFilesView(),
        engine: engine,
        size: const Size(390, 844),
        places: _places(),
      );
      await tester.tap(find.text('Work S3'));
      await _settle(tester);

      await tester.tap(find.byTooltip('New folder'));
      await _settle(tester);
      expect(find.text('CREATE FOLDER'), findsOneWidget);

      await tester.enterText(find.byKey(filesNameFieldKey), 'Trip');
      await tester.pump();
      await tester.tap(find.text('CREATE FOLDER'));
      await _settle(tester);

      expect(jsonDecode(engine.callsTo('newFolder').single.payload), {
        'parent': 'conn:s3',
        'name': 'Trip',
      });
    });
  });

  group('the item menu follows the place', () {
    testWidgets('a local file offers copy, move, rename and Move to Trash', (
      tester,
    ) async {
      final engine = _engine();
      await _pump(
        tester,
        PhoneFilesView(),
        engine: engine,
        size: const Size(390, 844),
        places: _places(),
      );
      await tester.tap(find.text('Home'));
      await _settle(tester);
      await tester.longPress(find.text('notes.md'));
      await _settle(tester);
      await tester.tap(find.byTooltip('More'));
      await _settle(tester);

      expect(find.text('Copy to…'), findsOneWidget);
      expect(find.text('Move to…'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Move to Trash'), findsOneWidget);
    });

    testWidgets('a read-only storage offers only Copy to', (tester) async {
      final engine = _engine(
        more: {
          'listNext': (_) => okEnvelope({
            'items': [entryJson('notes.md', size: 6000, parent: 'other:ro')],
            'done': true,
          }),
          'resolve': (payload) {
            final id = jsonDecode(payload)['id'] as String;
            return id == 'other:ro/notes.md'
                ? okEnvelope(
                    locationJson(
                      'other:ro/notes.md',
                      kind: 'conn',
                      backend: 'other',
                      capabilities: readOnlyCaps,
                    ),
                  )
                : failEnvelope('UNKNOWN_LOCATION');
          },
        },
      );
      final ro = FolderPath([FolderRef(id: 'other:ro/', title: 'Read only')]);
      await _pump(
        tester,
        PhoneFolderScreen(path: ro),
        engine: engine,
        size: const Size(390, 844),
      );
      await tester.longPress(find.text('notes.md'));
      await _settle(tester);
      await tester.tap(find.byTooltip('More'));
      await _settle(tester);

      expect(find.text('Copy to…'), findsOneWidget);
      expect(find.text('Rename'), findsNothing);
      expect(find.text('Move to Trash'), findsNothing);
      expect(find.text('DELETE'), findsNothing);
    });
  });

  group('delete wording', () {
    Future<void> pumpDelete(WidgetTester tester, DeleteStyle style) async {
      await _pump(
        tester,
        Scaffold(
          body: DeleteConfirmBody(
            name: 'brief.pdf',
            placeTitle: 'Home NAS',
            style: style,
          ),
        ),
        engine: _engine(),
        size: const Size(390, 844),
      );
    }

    testWidgets('local files go to the system Trash', (tester) async {
      await pumpDelete(tester, DeleteStyle.systemTrash);

      expect(find.text('Move “brief.pdf” to Trash?'), findsOneWidget);
      expect(
        find.text('Goes to the system Trash / Recycle Bin.'),
        findsOneWidget,
      );
      expect(find.text('MOVE TO TRASH'), findsOneWidget);
    });

    testWidgets('a storage with its own trash says so', (tester) async {
      await pumpDelete(tester, DeleteStyle.ownTrash);

      expect(find.text('Delete “brief.pdf”?'), findsOneWidget);
      expect(find.text('Home NAS keeps it in its own trash.'), findsOneWidget);
      expect(find.text('DELETE'), findsOneWidget);
    });

    testWidgets(
      'a storage without a trash says Delete forever with a warning',
      (tester) async {
        await pumpDelete(tester, DeleteStyle.forever);

        expect(find.text('Delete “brief.pdf” forever?'), findsOneWidget);
        expect(find.text('Home NAS has no trash'), findsOneWidget);
        expect(find.text("It can't be recovered after this."), findsOneWidget);
        expect(find.byType(ToneHoldButton), findsOneWidget);
      },
    );
  });

  group('name clash prompt', () {
    Future<FakeEngine> pumpClash(
      WidgetTester tester, {
      bool losesOld = true,
    }) async {
      final engine = _engine(
        more: {
          'transfersList': (_) => okEnvelope({
            'jobs': [
              jobJson(
                'job1',
                state: 'needs_answer',
                source: 'local:home/brief.pdf',
                dest: 'conn:s3',
                clash: {...clashJson(), 'replace_loses_old': losesOld},
              ),
            ],
          }),
          'transfersAnswer': (_) => okEnvelope(),
        },
      );
      await _pump(
        tester,
        const TransferClashHost(child: Scaffold(body: SizedBox())),
        engine: engine,
        size: const Size(390, 844),
      );
      // The queue polls once a second; the host asks at the first clash.
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      return engine;
    }

    testWidgets('a storage with no trash offers the unrecoverable Replace', (
      tester,
    ) async {
      await pumpClash(tester);

      expect(find.text('Already exists'), findsOneWidget);
      expect(
        find.text("REPLACE (THE OLD ONE CAN'T BE RECOVERED)"),
        findsOneWidget,
      );
      expect(find.text('SKIP'), findsOneWidget);
      expect(find.text('KEEP BOTH'), findsOneWidget);
      expect(find.text('Do this for the other 6 files'), findsOneWidget);
    });

    testWidgets('a place that keeps the old item offers a plain Replace', (
      tester,
    ) async {
      final engine = await pumpClash(tester, losesOld: false);

      expect(find.text('REPLACE'), findsOneWidget);
      expect(engine.callsTo('resolve'), isEmpty);
    });

    testWidgets('Keep both answers keep; the checkbox applies it to the rest', (
      tester,
    ) async {
      final engine = await pumpClash(tester);

      await tester.tap(find.text('Do this for the other 6 files'));
      await _settle(tester);
      await tester.tap(find.text('KEEP BOTH'));
      await _settle(tester);

      expect(jsonDecode(engine.callsTo('transfersAnswer').single.payload), {
        'id': 'job1',
        'target': 'conn:abc/brief.pdf',
        'action': 'keep',
        'apply_to_rest': true,
      });
    });
  });

  testWidgets('a clash of a second job is asked after the first is put off', (
    tester,
  ) async {
    final engine = _engine(
      more: {
        'transfersList': (_) => okEnvelope({
          'jobs': [
            for (final name in ['first.pdf', 'second.pdf'])
              jobJson(
                name,
                state: 'needs_answer',
                source: 'local:home/$name',
                dest: 'conn:s3',
                clash: clashJson(name: name),
              ),
          ],
        }),
      },
    );
    await _pump(
      tester,
      const TransferClashHost(child: Scaffold(body: SizedBox())),
      engine: engine,
      size: const Size(390, 844),
    );
    await _settle(tester);
    expect(find.textContaining('“first.pdf”'), findsOneWidget);

    Navigator.of(tester.element(find.byKey(clashSheetKey))).pop();
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(find.textContaining('“second.pdf”'), findsOneWidget);
  });

  group('Transfers states', () {
    testWidgets('each state shows its line and controls', (tester) async {
      final engine = _engine(
        more: {
          'transfersList': (_) => okEnvelope({
            'jobs': [
              _job('a', state: 'running', bytesDone: 62, bytesTotal: 100),
              _job('b', state: 'paused', source: 'local:home/photos.zip'),
              _job(
                'c',
                state: 'failed',
                source: 'local:home/budget.xlsx',
                errorMessage: "Home NAS can't be reached",
              ),
              _job(
                'd',
                state: 'needs_answer',
                source: 'local:home/plan.docx',
                clash: clashJson(),
              ),
              _job('e', state: 'queued', source: 'local:home/notes.md'),
            ],
          }),
        },
      );
      await _pump(
        tester,
        const Scaffold(body: TransfersView(desktop: true)),
        engine: engine,
        size: const Size(1280, 800),
      );

      expect(find.text('Copy “demo.mp4”'), findsOneWidget);
      expect(find.text('62%'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text("Stopped · Home NAS can't be reached"), findsOneWidget);
      expect(find.text('Waiting for your answer'), findsOneWidget);
      expect(find.text('Waiting'), findsOneWidget);
      expect(find.text('PAUSE ALL'), findsOneWidget);
      expect(find.text('RESUME ALL'), findsOneWidget);
      expect(find.text('CLEAR FINISHED'), findsOneWidget);
      expect(find.byTooltip('Retry'), findsOneWidget);
      expect(find.byTooltip('Resume'), findsOneWidget);
    });

    testWidgets('only copies offer Pause; a restore or sync can be cancelled', (
      tester,
    ) async {
      final engine = _engine(
        more: {
          'transfersList': (_) => okEnvelope({
            'jobs': [
              _job('a', kind: 'restore'),
              _job('b', kind: 'sync', state: 'queued'),
              _job('c', kind: 'pin'),
              _job('d'),
            ],
          }),
        },
      );
      await _pump(
        tester,
        const Scaffold(body: TransfersView(desktop: true)),
        engine: engine,
        size: const Size(1280, 800),
      );

      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(find.byTooltip('Cancel'), findsNWidgets(4));
    });

    testWidgets('Pause all reaches the engine', (tester) async {
      final engine = _engine(
        more: {
          'transfersList': (_) => okEnvelope({
            'jobs': [_job('a')],
          }),
        },
      );
      await _pump(
        tester,
        const Scaffold(body: TransfersView(desktop: true)),
        engine: engine,
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('PAUSE ALL'));
      await _settle(tester);

      expect(engine.callsTo('transfersPauseAll'), hasLength(1));
    });

    testWidgets('an empty queue says nothing is running', (tester) async {
      await _pump(
        tester,
        const Scaffold(body: TransfersView(desktop: true)),
        engine: _engine(),
        size: const Size(1280, 800),
      );

      expect(find.text('Nothing running'), findsWidgets);
      expect(find.text('PAUSE ALL'), findsNothing);
    });
  });
}
