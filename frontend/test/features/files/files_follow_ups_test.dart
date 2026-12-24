import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/platform/folder_access.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/folder_entries.dart';
import 'package:syncter/src/features/files/application/files_workspace.dart';
import 'package:syncter/src/features/files/application/thumbnail_queue.dart';
import 'package:syncter/src/features/files/application/transfer_queue.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/data/transfers_service.dart';
import 'package:syncter/src/features/files/domain/file_actions.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/files/presentation/files_image.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';

import 'files_test_support.dart';

class _EmptyStore implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

final _home = FolderPath([FolderRef(id: 'local:home', title: 'Home')]);
final _s3 = FolderPath([FolderRef(id: 'conn:s3', title: 'Work S3')]);

Map<String, dynamic> _copyOk(String path) =>
    okEnvelope({'path': path, 'size': 6000, 'cached': false});

/// Records the paths the system opener was asked to open.
class _Opener {
  final List<String> opened = [];

  void install(WidgetTester tester) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('open_file'), (
          call,
        ) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          opened.add(args['file_path'] as String);
          return jsonEncode({'type': 0, 'message': 'done'});
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('open_file'), null);
    });
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> waitUntilAsync(Future<bool> Function() condition) async {
  for (var i = 0; i < 500; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('condition not met');
}

void main() {
  group('SVG and HEIC', () {
    test('an SVG has a preview and a thumbnail, a HEIC neither', () {
      expect(isPreviewable('logo.svg'), isTrue);
      expect(hasThumbnail('logo.svg'), isTrue);
      expect(isPreviewable('IMG_1.HEIC'), isFalse);
      expect(hasThumbnail('IMG_1.HEIC'), isFalse);
      expect(opensInSystemApp('IMG_1.HEIC'), isTrue);
      expect(opensInSystemApp('logo.svg'), isFalse);
    });

    testWidgets('an SVG is drawn by flutter_svg, a PNG by the image preview', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              filePicture('logo.svg', '/Users/me/logo.svg', maxDimension: 512),
              filePicture(
                'photo.png',
                '/Users/me/photo.png',
                maxDimension: 512,
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets("an SVG that can't be drawn shows a short message", (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('files-svg-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/broken.svg')..writeAsStringSync('<svg');
      await tester.pumpWidget(
        MaterialApp(home: filePicture('broken.svg', file.path)),
      );

      for (
        var i = 0;
        i < 50 && find.text("Couldn't show this image.").evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(find.text("Couldn't show this image."), findsOneWidget);
      expect(find.textContaining('Could not render'), findsNothing);
    });

    test('a thumbnail is requested for an SVG under the cap', () async {
      final engine = FakeEngine({
        'localCopy': (_) => _copyOk('/Users/me/logo.svg'),
      });
      final queue = ThumbnailQueue(LocationsService(engine.invoke));

      final path = await queue.request(
        FileEntry.fromJson(entryJson('logo.svg', size: 2000)),
        token: 'svg-1',
      );

      expect(path, '/Users/me/logo.svg');
      expect(engine.callsTo('localCopy'), hasLength(1));
    });

    testWidgets('tapping a HEIC opens it with the system app, not a preview', (
      tester,
    ) async {
      final opener = _Opener()..install(tester);
      final engine = FakeEngine({
        'list': (_) => okEnvelope({
          'locations': [locationJson('local:home', capabilities: localCaps)],
        }),
        'resolve': (_) =>
            okEnvelope(locationJson('local:home', capabilities: localCaps)),
        'listStart': (_) => okEnvelope({
          'listing_id': 'l0123456789abcdef',
          'listed_at': '2026-12-20T00:00:00Z',
          'cached': false,
        }),
        'listNext': (_) => okEnvelope({
          'items': [entryJson('IMG_1.heic', size: 2000)],
          'done': true,
        }),
        'localCopy': (_) => _copyOk('/Users/me/IMG_1.heic'),
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
            locationsServiceProvider.overrideWithValue(
              LocationsService(engine.invoke),
            ),
            transfersServiceProvider.overrideWithValue(
              TransfersService(engine.invoke),
            ),
          ],
          child: MaterialApp(home: PhoneFolderScreen(path: _home)),
        ),
      );
      await _settle(tester);

      await tester.tap(find.text('IMG_1.heic'));
      await _settle(tester);

      expect(opener.opened, ['/Users/me/IMG_1.heic']);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.text('Copy to…'), findsNothing);
    });
  });

  group('refresh after a finished job', () {
    late FakeEngine engine;
    late ProviderContainer container;

    /// Sets up a queue whose one upload finishes into [dest].
    void arrange({required String dest, required FolderPath open}) {
      engine = FakeEngine({
        'listStart': (_) => okEnvelope({
          'listing_id': 'l0123456789abcdef',
          'listed_at': '2026-12-20T00:00:00Z',
          'cached': false,
        }),
        'listNext': (_) => okEnvelope({'items': const [], 'done': true}),
        'transfersAddUpload': (_) => okEnvelope({
          'jobs': [jobJson('j1', kind: 'upload', state: 'queued', dest: dest)],
        }),
        'transfersList': (_) => okEnvelope({
          'jobs': [
            if (engine.callsTo('transfersAddUpload').isNotEmpty)
              jobJson('j1', kind: 'upload', state: 'done', dest: dest),
          ],
        }),
      });
      container = ProviderContainer(
        overrides: [
          filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
          locationsServiceProvider.overrideWithValue(
            LocationsService(engine.invoke),
          ),
          transfersServiceProvider.overrideWithValue(
            TransfersService(engine.invoke),
          ),
        ],
      );
      addTearDown(container.dispose);
      // The workspace is auto-disposed; a listener keeps the open tabs.
      container.listen(filesWorkspaceControllerProvider, (_, _) {});
      container.read(filesWorkspaceControllerProvider.notifier).open(open);
    }

    Future<void> uploadOne() async {
      await container.read(transferQueueProvider.future);
      await container
          .read(transferQueueProvider.notifier)
          .addUploads(
            paths: const ['/Users/me/a.txt'],
            dest: 'local:home',
            places: (from: 'This device', to: 'Home'),
          );
    }

    List<FakeCall> refreshesOf(String id) => [
      for (final call in engine.callsTo('listStart'))
        if (jsonDecode(call.payload)['id'] == id &&
            jsonDecode(call.payload)['refresh'] == true)
          call,
    ];

    Future<void> flush() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('picked items stay readable until their transfers are done', () async {
      const access = MethodChannel('org.syncter/folder_access');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            access,
            (call) async => 'bm:${call.arguments['path']}',
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(access, null),
      );
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      Future<List<String>> kept() async => [
        for (final row in await database.select(database.appPreferences).get())
          if (row.key.contains('bookmark')) row.value,
      ];
      var jobs = [jobJson('j1', kind: 'upload', state: 'failed')];
      engine = FakeEngine({
        'transfersAddUpload': (_) => okEnvelope({
          'jobs': [jobJson('j1', kind: 'upload', state: 'queued')],
        }),
        'transfersAddDownload': (_) => okEnvelope({
          'jobs': [jobJson('j2', kind: 'download', state: 'queued')],
        }),
        'transfersList': (_) => okEnvelope({'jobs': jobs}),
      });
      container = ProviderContainer(
        overrides: [
          transfersServiceProvider.overrideWithValue(
            TransfersService(engine.invoke),
          ),
          folderAccessServiceProvider.overrideWithValue(
            FolderAccessService(database, enabled: true),
          ),
          filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
        ],
      );
      addTearDown(container.dispose);
      container.listen(transferQueueProvider, (_, _) {});
      final queue = container.read(transferQueueProvider.notifier);

      await uploadOne();
      await queue.addDownloads(
        sources: const ['conn:s3/x'],
        folder: '/Users/me/Out',
        places: (from: 'Work S3', to: 'Out'),
      );
      await waitUntilAsync(() async => (await kept()).length == 2);
      await queue.refresh();
      await flush();
      expect(await kept(), ['bm:/Users/me/a.txt', 'bm:/Users/me/Out']);

      jobs = [
        jobJson('j1', kind: 'upload', state: 'done'),
        jobJson('j2', kind: 'download', state: 'cancelled'),
      ];
      await queue.refresh();
      await waitUntilAsync(() async => (await kept()).isEmpty);
    });

    test('a finished upload refreshes the open folder once', () async {
      arrange(dest: 'local:home', open: _home);
      container.listen(folderEntriesProvider('local:home'), (_, _) {});
      await flush();

      await uploadOne();
      await flush();
      await waitUntil(() => refreshesOf('local:home').isNotEmpty);
      // A later read of the same done job does not refresh again.
      await container.read(transferQueueProvider.notifier).refresh();
      await flush();

      expect(refreshesOf('local:home'), hasLength(1));
    });

    test('a finished job into another folder refreshes nothing', () async {
      arrange(dest: 'local:home', open: _s3);
      container.listen(folderEntriesProvider('conn:s3'), (_, _) {});
      await flush();

      await uploadOne();
      await flush();

      expect(refreshesOf('local:home'), isEmpty);
      expect(refreshesOf('conn:s3'), isEmpty);
    });
  });

  group('folders a job changed', () {
    /// A queue whose jobs the test sets, and listings of [open].
    ({ProviderContainer container, FakeEngine engine}) arrange(
      List<Map<String, dynamic>> Function() jobs, {
      required List<String> open,
    }) {
      final engine = FakeEngine({
        'listStart': (payload) => okEnvelope({
          'listing_id': 'list:${jsonDecode(payload)['id']}',
          'listed_at': '2026-12-20T00:00:00Z',
          'cached': false,
        }),
        'listNext': (_) => okEnvelope({'items': const [], 'done': true}),
        'transfersList': (_) => okEnvelope({'jobs': jobs()}),
      });
      final container = ProviderContainer(
        overrides: [
          filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
          locationsServiceProvider.overrideWithValue(
            LocationsService(engine.invoke),
          ),
          transfersServiceProvider.overrideWithValue(
            TransfersService(engine.invoke),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(transferQueueProvider, (_, _) {});
      for (final id in open) {
        container.listen(folderEntriesProvider(id), (_, _) {});
      }
      return (container: container, engine: engine);
    }

    Future<List<String>> refreshedAfter(
      Map<String, dynamic> running,
      Map<String, dynamic> ended, {
      required List<String> open,
    }) async {
      var jobs = [running];
      final setup = arrange(() => jobs, open: open);
      await setup.container.read(transferQueueProvider.future);
      jobs = [ended];
      await setup.container.read(transferQueueProvider.notifier).refresh();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      return [
        for (final call in setup.engine.callsTo('listStart'))
          if (jsonDecode(call.payload)['refresh'] == true)
            jsonDecode(call.payload)['id'] as String,
      ];
    }

    test("a connection's top folder is read again after an upload", () async {
      // The engine writes the place without the slash the app opens it with.
      expect(
        await refreshedAfter(
          jobJson('j1', kind: 'upload', dest: 'conn:s3'),
          jobJson('j1', kind: 'upload', state: 'done', dest: 'conn:s3'),
          open: ['conn:s3', 'conn:s3/docs'],
        ),
        ['conn:s3'],
      );
    });

    test(
      'a move reads both ends again, also when it failed part way',
      () async {
        for (final state in ['done', 'failed', 'cancelled']) {
          final job = jobJson(
            'j1',
            kind: 'move',
            state: state,
            source: 'conn:s3/old/a%20b.txt',
            dest: 'local:home/new',
          );
          expect(
            await refreshedAfter(
              {...job, 'state': 'running'},
              job,
              open: ['conn:s3/old', 'local:home/new', 'conn:s3/other'],
            ),
            ['conn:s3/old', 'local:home/new'],
            reason: state,
          );
        }
      },
    );

    test('a copy leaves the folder it came from alone', () async {
      expect(
        await refreshedAfter(
          jobJson('j1', source: 'conn:s3/old/a.txt', dest: 'local:home/new'),
          jobJson(
            'j1',
            state: 'done',
            source: 'conn:s3/old/a.txt',
            dest: 'local:home/new',
          ),
          open: ['conn:s3/old', 'local:home/new'],
        ),
        ['local:home/new'],
      );
    });

    test(
      'a sync, a kept copy and a restore read their folders again',
      () async {
        final sync = jobJson(
          's',
          kind: 'sync',
          state: 'done',
          source: 'pair:p1/a',
          dest: 'pair:p1/b',
        );
        expect(
          await refreshedAfter(
            {...sync, 'state': 'running'},
            sync,
            open: ['pair:p1/a', 'pair:p1/a/docs', 'pair:p2/a'],
          ),
          ['pair:p1/a', 'pair:p1/a/docs'],
        );
        final pin = jobJson(
          'p',
          kind: 'pin',
          state: 'done',
          source: 'conn:s3/docs/plan.pdf',
          dest: 'pin:k1',
        );
        expect(
          await refreshedAfter(
            {...pin, 'state': 'running'},
            pin,
            open: ['conn:s3/docs', 'conn:s3'],
          ),
          ['conn:s3/docs'],
        );
        final restore = jobJson(
          'r',
          kind: 'restore',
          state: 'done',
          source: 'snap:tok/abc/Users/me/a.txt',
          dest: 'local:home/docs',
        );
        expect(
          await refreshedAfter(
            {...restore, 'state': 'running'},
            restore,
            open: ['local:home/docs', 'local:home'],
          ),
          ['local:home/docs'],
        );
      },
    );

    test('a launch refreshes nothing for jobs of an earlier run', () async {
      final done = jobJson('j1', state: 'done', dest: 'local:home');
      expect(await refreshedAfter(done, done, open: ['local:home']), isEmpty);
    });

    test('the queue goes on after it was rebuilt', () async {
      var jobs = [jobJson('j1', bytesDone: 1, bytesTotal: 10)];
      final setup = arrange(() => jobs, open: const []);
      final container = setup.container;
      await container.read(transferQueueProvider.future);
      container.invalidate(transferQueueProvider);
      await container.read(transferQueueProvider.future);

      jobs = [jobJson('j1', bytesDone: 9, bytesTotal: 10)];
      await container.read(transferQueueProvider.notifier).refresh();

      expect(container.read(transferQueueProvider).value!.single.bytesDone, 9);
    });
  });

  group('refresh after a finished job on a phone', () {
    final docs = FolderPath([FolderRef(id: 'local:docs', title: 'Docs')]);
    late FakeEngine engine;
    late ProviderContainer container;

    /// Opens [page] as a phone folder page; the one upload finishes into home.
    Future<void> openPage(WidgetTester tester, FolderPath page) async {
      engine = FakeEngine({
        'resolve': (_) =>
            okEnvelope(locationJson(page.locationId, capabilities: localCaps)),
        'listStart': (_) => okEnvelope({
          'listing_id': 'l0123456789abcdef',
          'listed_at': '2026-12-20T00:00:00Z',
          'cached': false,
        }),
        'listNext': (_) => okEnvelope({'items': const [], 'done': true}),
        'transfersAddUpload': (_) => okEnvelope({
          'jobs': [
            jobJson('j1', kind: 'upload', state: 'queued', dest: 'local:home'),
          ],
        }),
        'transfersList': (_) => okEnvelope({
          'jobs': [
            if (engine.callsTo('transfersAddUpload').isNotEmpty)
              jobJson('j1', kind: 'upload', state: 'done', dest: 'local:home'),
          ],
        }),
      });
      container = ProviderContainer(
        overrides: [
          filesPreferencesStoreProvider.overrideWithValue(_EmptyStore()),
          locationsServiceProvider.overrideWithValue(
            LocationsService(engine.invoke),
          ),
          transfersServiceProvider.overrideWithValue(
            TransfersService(engine.invoke),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(transferQueueProvider, (_, _) {});
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: PhoneFolderScreen(path: page)),
        ),
      );
      await _settle(tester);
    }

    Future<void> uploadIntoHome(WidgetTester tester) async {
      await container
          .read(transferQueueProvider.notifier)
          .addUploads(
            paths: const ['/Users/me/a.txt'],
            dest: 'local:home',
            places: (from: 'This device', to: 'Home'),
          );
      await _settle(tester);
    }

    List<FakeCall> refreshesOfHome() => [
      for (final call in engine.callsTo('listStart'))
        if (jsonDecode(call.payload)['id'] == 'local:home' &&
            jsonDecode(call.payload)['refresh'] == true)
          call,
    ];

    testWidgets('a finished job into the open phone folder refreshes it once', (
      tester,
    ) async {
      await openPage(tester, _home);

      await uploadIntoHome(tester);
      expect(refreshesOfHome(), hasLength(1));

      // A later read of the same done job does not refresh again.
      await container.read(transferQueueProvider.notifier).refresh();
      await _settle(tester);
      expect(refreshesOfHome(), hasLength(1));
    });

    testWidgets('a finished job refreshes nothing on another phone folder', (
      tester,
    ) async {
      await openPage(tester, docs);

      await uploadIntoHome(tester);

      expect(refreshesOfHome(), isEmpty);
    });
  });
}
