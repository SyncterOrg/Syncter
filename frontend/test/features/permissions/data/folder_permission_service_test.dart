import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/folder_access');
  final calls = <MethodCall>[];
  late AppDatabase db;

  FolderPermissionService service(TargetPlatform platform) =>
      FolderPermissionService(db, channel: channel, platform: platform);

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    calls.clear();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
  });

  void mockChannel(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  Future<String?> storedBookmark(String path) async {
    final row = await (db.select(
      db.appPreferences,
    )..where((t) => t.key.equals('folder_bookmark:$path'))).getSingleOrNull();
    return row?.value;
  }

  test('desktop platforms do nothing and report not needed', () async {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      final s = service(platform);
      await s.remember('/a');
      expect(await s.statusFor('/a'), const FolderAccessStatus.notNeeded('/a'));
      expect(await s.statusAll(), isEmpty);
      expect(await s.pickFolder(), isNull);
      expect(await s.beginAccess('/a'), isTrue);
      await s.endAccess('/a');
      expect(
        await s.downloadIcloudItems(const ['/a']),
        const IcloudDownloadResult.none(),
      );
      await s.cancelIcloudDownload();
    }
    expect(calls, isEmpty);
  });

  test('remember stores bookmark and statusFor is ok', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:${call.arguments['path']}';
      if (call.method == 'status') {
        return {'state': 'ok', 'path': call.arguments['path']};
      }
      return null;
    });
    final s = service(TargetPlatform.macOS);
    await s.remember('/Work');
    expect(await storedBookmark('/Work'), 'bm:/Work');

    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.ok);
    expect(status.isUsable, isTrue);
    expect(status.needsRenewal, isFalse);
    expect(status.resolvedPath, '/Work');
  });

  test('missing bookmark needs renewal without calling channel', () async {
    mockChannel((call) async => null);
    final s = service(TargetPlatform.iOS);
    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.missing);
    expect(status.needsRenewal, isTrue);
    expect(calls, isEmpty);
  });

  test('stale bookmark is refreshed and saved again', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      if (call.method == 'status') {
        return {'state': 'stale', 'path': '/Work', 'bookmark': 'bm:fresh'};
      }
      return null;
    });
    final s = service(TargetPlatform.macOS);
    await s.remember('/Work');
    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.stale);
    expect(status.bookmark, 'bm:fresh');
    // On macOS a stale bookmark was refreshed and stays usable.
    expect(status.isUsable, isTrue);
    expect(status.needsRenewal, isFalse);
    expect(await storedBookmark('/Work'), 'bm:fresh');
  });

  test('stale bookmark on iOS needs the folder chosen again', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      if (call.method == 'status') {
        return {'state': 'stale', 'path': '/Work'};
      }
      return null;
    });
    final s = service(TargetPlatform.iOS);
    await s.remember('/Work');
    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.stale);
    expect(status.isUsable, isFalse);
    expect(status.needsRenewal, isTrue);
    expect(status.needsRepick, isTrue);
  });

  test('refreshed iOS bookmark is saved and stays usable', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      if (call.method == 'status') {
        return {'state': 'ok', 'path': '/Work', 'bookmark': 'bm:fresh'};
      }
      return null;
    });
    final s = service(TargetPlatform.iOS);
    await s.remember('/Work');
    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.ok);
    expect(status.isUsable, isTrue);
    expect(status.bookmark, 'bm:fresh');
    expect(await storedBookmark('/Work'), 'bm:fresh');
  });

  test('moved bookmark resolves new path and is saved again', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      if (call.method == 'status') {
        return {
          'state': 'moved',
          'path': '/Volumes/New/Work',
          'bookmark': 'bm:moved',
        };
      }
      return null;
    });
    final s = service(TargetPlatform.macOS);
    await s.remember('/Work');
    final status = await s.statusFor('/Work');
    expect(status.state, FolderAccessState.moved);
    expect(status.path, '/Work');
    expect(status.resolvedPath, '/Volumes/New/Work');
    expect(status.effectivePath, '/Volumes/New/Work');
    expect(status.moved, isTrue);
    expect(status.isUsable, isTrue);
    expect(status.needsRenewal, isFalse);
    expect(await storedBookmark('/Work'), 'bm:moved');
  });

  test('gone and denied states need the folder chosen again', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      if (call.method == 'status') {
        return {
          'state': call.arguments['path'] == '/gone' ? 'gone' : 'denied',
          'path': call.arguments['path'],
        };
      }
      return null;
    });
    final s = service(TargetPlatform.macOS);
    await s.remember('/gone');
    await s.remember('/denied');
    expect((await s.statusFor('/gone')).state, FolderAccessState.gone);
    expect((await s.statusFor('/denied')).state, FolderAccessState.denied);
    expect((await s.statusFor('/gone')).needsRenewal, isTrue);
    expect((await s.statusFor('/denied')).needsRenewal, isTrue);
  });

  test('channel error on status reports gone', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:old';
      throw PlatformException(code: 'resolve_failed');
    });
    final s = service(TargetPlatform.macOS);
    await s.remember('/Work');
    expect((await s.statusFor('/Work')).state, FolderAccessState.gone);
  });

  test('statusAll reports every saved bookmark and refreshes each', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:${call.arguments['path']}';
      if (call.method == 'status') {
        final path = call.arguments['path'] as String;
        if (path == '/a') return {'state': 'ok', 'path': path};
        return {'state': 'gone', 'path': path};
      }
      return null;
    });
    final s = service(TargetPlatform.iOS);
    await s.remember('/a');
    await s.remember('/b');
    final all = await s.statusAll();
    expect(all.keys, containsAll(['/a', '/b']));
    expect(all['/a']!.state, FolderAccessState.ok);
    expect(all['/b']!.state, FolderAccessState.gone);
  });

  test('iOS folder picker saves bookmark, cancel returns null', () async {
    var cancelled = false;
    mockChannel((call) async {
      if (call.method == 'pickFolder') {
        if (cancelled) return null;
        return {'path': '/On My iPhone/Work', 'bookmark': 'bm:work'};
      }
      return null;
    });
    final s = service(TargetPlatform.iOS);
    final picked = await s.pickFolder();
    expect(picked?.state, FolderAccessState.ok);
    expect(picked?.path, '/On My iPhone/Work');
    expect(await storedBookmark('/On My iPhone/Work'), 'bm:work');

    cancelled = true;
    expect(await s.pickFolder(), isNull);
  });

  test('beginAccess and endAccess wrap a backup on iOS', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:work';
      if (call.method == 'beginAccess') return {'granted': true};
      return null;
    });
    final s = service(TargetPlatform.iOS);
    expect(await s.beginAccess('/Work'), isFalse);
    await s.remember('/Work');
    expect(await s.beginAccess('/Work'), isTrue);
    expect(calls.last.arguments, {'path': '/Work', 'bookmark': 'bm:work'});
    await s.endAccess('/Work');
    expect(calls.last.method, 'endAccess');
  });

  test('iCloud download returns failed files and supports cancel', () async {
    mockChannel((call) async {
      if (call.method == 'downloadICloud') {
        return {
          'total': 2,
          'downloaded': 2,
          'failed': ['/Work/iCloud-only.pages'],
          'cancelled': false,
        };
      }
      if (call.method == 'cancelICloud') return null;
      return null;
    });
    final s = service(TargetPlatform.iOS);
    final result = await s.downloadIcloudItems(const ['/Work']);
    expect(result.total, 2);
    expect(result.downloaded, 2);
    expect(result.failedPaths, ['/Work/iCloud-only.pages']);
    expect(result.cancelled, isFalse);
    await s.cancelIcloudDownload();
    expect(calls.last.method, 'cancelICloud');
  });

  test('downloads from iCloud run one after another', () async {
    var running = 0;
    var most = 0;
    mockChannel((call) async {
      running++;
      if (running > most) most = running;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      running--;
      if (call.arguments['paths'].first == '/bad') {
        throw PlatformException(code: 'gone');
      }
      return {'total': 0, 'downloaded': 0, 'failed': const <String>[]};
    });
    final s = service(TargetPlatform.iOS);
    final failed = s.downloadIcloudItems(const ['/bad']);
    final scheduled = s.downloadIcloudItems(const [
      '/Work',
    ], placeholdersOnly: true);
    await expectLater(failed, throwsA(isA<IcloudDownloadException>()));
    await scheduled;
    expect(most, 1);
    expect(calls.map((call) => call.arguments['placeholdersOnly']), [
      false,
      true,
    ]);
  });

  test(
    'scheduled work keeps every chosen folder open, also new ones',
    () async {
      mockChannel((call) async {
        if (call.method == 'create') return 'bm:${call.arguments['path']}';
        if (call.method == 'beginAccess') return {'granted': true};
        return null;
      });
      List<Object?> opened() => [
        for (final call in calls)
          if (call.method == 'beginAccess') call.arguments['path'],
      ];
      final s = service(TargetPlatform.iOS);
      await s.remember('/a');
      expect(opened(), isEmpty);

      await s.holdAll();
      await s.holdAll();
      expect(opened(), ['/a']);

      await s.remember('/b');
      expect(opened(), ['/a', '/b']);
    },
  );

  test(
    'iCloud channel failure throws a typed failure, not whole folders',
    () async {
      mockChannel((call) async {
        if (call.method == 'downloadICloud') {
          throw PlatformException(code: 'busy');
        }
        return null;
      });
      final s = service(TargetPlatform.iOS);
      await expectLater(
        s.downloadIcloudItems(const ['/Work']),
        throwsA(
          isA<IcloudDownloadException>().having((e) => e.code, 'code', 'busy'),
        ),
      );
    },
  );

  test('macOS beginAccess and endAccess balance the saved bookmark', () async {
    mockChannel((call) async {
      if (call.method == 'create') return 'bm:work';
      if (call.method == 'beginAccess') return {'granted': true};
      return null;
    });
    final s = service(TargetPlatform.macOS);
    expect(await s.beginAccess('/Work'), isFalse);
    await s.remember('/Work');
    expect(await s.beginAccess('/Work'), isTrue);
    expect(calls.last.arguments, {'path': '/Work', 'bookmark': 'bm:work'});
    await s.endAccess('/Work');
    expect(calls.last.method, 'endAccess');
  });
}
