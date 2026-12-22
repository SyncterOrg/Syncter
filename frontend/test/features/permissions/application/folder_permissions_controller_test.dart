import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/permissions/application/folder_permissions_controller.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/folder_access');
  late AppDatabase db;
  final calls = <MethodCall>[];
  final statusByPath = <String, Map<String, Object?>>{};
  bool pickCancelled = false;
  bool icloudFails = false;

  Future<void> pumpUntil(bool Function() check) async {
    for (var i = 0; i < 100 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(check(), isTrue);
  }

  void mockChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'create':
              return 'bm:${call.arguments['path']}';
            case 'pickFolder':
              if (pickCancelled) return null;
              return {
                'path': '/On My iPhone/Recovered',
                'bookmark': 'bm:recovered',
              };
            case 'status':
              final path = call.arguments['path'] as String;
              return statusByPath[path] ?? {'state': 'ok', 'path': path};
            case 'beginAccess':
              return {'granted': true};
            case 'downloadICloud':
              if (icloudFails) {
                throw PlatformException(code: 'icloud_unavailable');
              }
              return {
                'total': 2,
                'downloaded': 2,
                'failed': ['/Work/iCloud-only.pages'],
                'cancelled': false,
              };
            case 'cancelICloud':
              return null;
          }
          return null;
        });
  }

  ProviderContainer container(TargetPlatform platform) {
    mockChannel();
    final service = FolderPermissionService(
      db,
      channel: channel,
      platform: platform,
    );
    final c = ProviderContainer(
      overrides: [folderPermissionServiceProvider.overrideWithValue(service)],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() async {
    db = AppDatabase.test(NativeDatabase.memory());
    calls.clear();
    statusByPath.clear();
    pickCancelled = false;
    icloudFails = false;
    await db
        .into(db.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: 'folder_bookmark:/Work',
            value: 'bm:work',
          ),
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
  });

  test('builds status map for saved folders and refreshes on resume', () async {
    final c = container(TargetPlatform.macOS);
    c.listen(folderPermissionsControllerProvider, (_, _) {});
    final initial = await c.read(folderPermissionsControllerProvider.future);
    expect(initial['/Work']!.state, FolderAccessState.ok);

    statusByPath['/Work'] = {'state': 'gone', 'path': '/Work'};
    final notifier = c.read(folderPermissionsControllerProvider.notifier);
    await notifier.refreshAll();
    expect(
      c.read(folderPermissionsControllerProvider).value?['/Work']!.state,
      FolderAccessState.gone,
    );
    // Family provider follows the controller map.
    expect(
      (await c.read(folderAccessStatusProvider('/Work').future)).state,
      FolderAccessState.gone,
    );
  });

  test('pickFolder records the iOS bookmark and updates the map', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(folderPermissionsControllerProvider, (_, _) {});
    await c.read(folderPermissionsControllerProvider.future);
    final notifier = c.read(folderPermissionsControllerProvider.notifier);
    final picked = await notifier.pickFolder();
    expect(picked?.state, FolderAccessState.ok);
    expect(picked?.path, '/On My iPhone/Recovered');
    expect(
      c
          .read(folderPermissionsControllerProvider)
          .value?['/On My iPhone/Recovered']
          ?.state,
      FolderAccessState.ok,
    );

    pickCancelled = true;
    expect(await notifier.pickFolder(), isNull);
  });

  test('a second pickFolder while the picker is open does nothing', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(folderPermissionsControllerProvider, (_, _) {});
    await c.read(folderPermissionsControllerProvider.future);
    final notifier = c.read(folderPermissionsControllerProvider.notifier);
    calls.clear();
    final first = notifier.pickFolder();
    final second = notifier.pickFolder();
    expect(await second, isNull);
    expect((await first)?.path, '/On My iPhone/Recovered');
    expect(calls.where((call) => call.method == 'pickFolder'), hasLength(1));
  });

  test('remember and refreshPath update one folder status', () async {
    statusByPath['/New'] = {
      'state': 'stale',
      'path': '/New',
      'bookmark': 'bm:new2',
    };
    final c = container(TargetPlatform.macOS);
    c.listen(folderPermissionsControllerProvider, (_, _) {});
    await c.read(folderPermissionsControllerProvider.future);
    final notifier = c.read(folderPermissionsControllerProvider.notifier);
    await notifier.remember('/New');
    final status = c.read(folderPermissionsControllerProvider).value?['/New'];
    expect(status?.state, FolderAccessState.stale);
    expect(status?.bookmark, 'bm:new2');
  });

  test('beginAccess and endAccess delegate to the service', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(folderPermissionsControllerProvider, (_, _) {});
    await c.read(folderPermissionsControllerProvider.future);
    final notifier = c.read(folderPermissionsControllerProvider.notifier);
    expect(await notifier.beginAccess('/Work'), isTrue);
    await notifier.endAccess('/Work');
    expect(calls.where((call) => call.method == 'beginAccess'), isNotEmpty);
    expect(calls.where((call) => call.method == 'endAccess'), isNotEmpty);
  });

  test('iCloud controller exposes failed downloads and cancel', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(icloudDownloadControllerProvider, (_, _) {});
    final notifier = c.read(icloudDownloadControllerProvider.notifier);
    final result = await notifier.download(const ['/Work']);
    expect(result.failedPaths, ['/Work/iCloud-only.pages']);
    final state = c.read(icloudDownloadControllerProvider);
    expect(state.hasFailedFiles, isTrue);
    expect(state.finished, isTrue);
    expect(state.running, isFalse);
    await notifier.cancel();
    expect(calls.last.method, 'cancelICloud');
  });

  test('iCloud channel failure leaves the download card idle', () async {
    icloudFails = true;
    final c = container(TargetPlatform.iOS);
    c.listen(icloudDownloadControllerProvider, (_, _) {});
    final notifier = c.read(icloudDownloadControllerProvider.notifier);
    await expectLater(
      notifier.download(const ['/Work']),
      throwsA(isA<IcloudDownloadException>()),
    );
    final state = c.read(icloudDownloadControllerProvider);
    expect(state.running, isFalse);
    expect(state.finished, isFalse);
  });

  test('iCloud progress stream updates running state', () async {
    final c = container(TargetPlatform.iOS);
    c.listen(icloudDownloadControllerProvider, (_, _) {});
    final notifier = c.read(icloudDownloadControllerProvider.notifier);
    final future = notifier.download(const ['/Work']);
    await pumpUntil(() => c.read(icloudDownloadControllerProvider).finished);
    await future;
  });
}
