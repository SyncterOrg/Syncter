import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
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

final _home = FolderPath([FolderRef(id: 'local:home/', title: 'Home')]);
final _s3 = FolderPath([FolderRef(id: 'conn:s3/', title: 'Work S3')]);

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
          'locations': [locationJson('local:home/', capabilities: localCaps)],
        }),
        'resolve': (_) =>
            okEnvelope(locationJson('local:home/', capabilities: localCaps)),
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
          'jobs': [jobJson('j1', kind: 'upload', state: 'done', dest: dest)],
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
            dest: 'local:home/',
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

    test('a finished upload refreshes the open folder once', () async {
      arrange(dest: 'local:home/', open: _home);
      container.listen(folderEntriesProvider('local:home/'), (_, _) {});
      await flush();

      await uploadOne();
      await flush();
      await waitUntil(() => refreshesOf('local:home/').isNotEmpty);
      // A later read of the same done job does not refresh again.
      await container.read(transferQueueProvider.notifier).refresh();
      await flush();

      expect(refreshesOf('local:home/'), hasLength(1));
    });

    test('a finished job into another folder refreshes nothing', () async {
      arrange(dest: 'local:home/', open: _s3);
      container.listen(folderEntriesProvider('local:home/'), (_, _) {});
      await flush();

      await uploadOne();
      await flush();

      expect(refreshesOf('local:home/'), isEmpty);
    });
  });

  group('refresh after a finished job on a phone', () {
    final docs = FolderPath([FolderRef(id: 'local:docs/', title: 'Docs')]);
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
            jobJson('j1', kind: 'upload', state: 'queued', dest: 'local:home/'),
          ],
        }),
        'transfersList': (_) => okEnvelope({
          'jobs': [
            jobJson('j1', kind: 'upload', state: 'done', dest: 'local:home/'),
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
            dest: 'local:home/',
            places: (from: 'This device', to: 'Home'),
          );
      await _settle(tester);
    }

    List<FakeCall> refreshesOfHome() => [
      for (final call in engine.callsTo('listStart'))
        if (jsonDecode(call.payload)['id'] == 'local:home/' &&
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
