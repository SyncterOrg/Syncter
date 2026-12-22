import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/storage_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/storage_access');
  final calls = <MethodCall>[];
  Map<String, Object?>? nextStatus;
  String? protectedName;

  StorageAccessService androidService() =>
      StorageAccessService(channel: channel, platform: TargetPlatform.android);

  setUp(() {
    calls.clear();
    nextStatus = {'state': 'denied', 'granted': false, 'allFiles': true};
    protectedName = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'status':
              return nextStatus;
            case 'request':
              return nextStatus;
            case 'isProtectedFolder':
              return protectedName;
            case 'openAppSettings':
            case 'openNotificationSettings':
              return true;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('platforms without storage permission', () {
    test('desktop and web report not needed without calling channel', () async {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.iOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        final service = StorageAccessService(
          channel: channel,
          platform: platform,
        );
        final status = await service.status();
        expect(status.state, StorageAccessState.notNeeded);
        expect(status.isAllowed, isTrue);
        expect(status.isNeedsAccess, isFalse);
        expect(await service.request(), const StorageAccessStatus.notNeeded());
        expect(await service.isProtectedFolder('/a/Android/data/b'), isFalse);
        await service.openAppSettings();
        await service.openNotificationSettings();
      }
      final web = StorageAccessService(
        channel: channel,
        platform: TargetPlatform.android,
        isWeb: true,
      );
      expect((await web.status()).state, StorageAccessState.notNeeded);
      expect(calls, isEmpty);
    });
  });

  group('Android status', () {
    test('parses granted, denied and permanently denied', () async {
      final service = androidService();

      nextStatus = {
        'state': 'granted',
        'granted': true,
        'allFiles': true,
        'apiLevel': 34,
      };
      var status = await service.status();
      expect(status.state, StorageAccessState.granted);
      expect(status.isAllowed, isTrue);
      expect(status.usesAllFilesSettings, isTrue);
      expect(status.apiLevel, 34);

      nextStatus = {
        'state': 'denied',
        'granted': false,
        'allFiles': false,
        'apiLevel': 28,
      };
      status = await service.status();
      expect(status.state, StorageAccessState.denied);
      expect(status.isDenied, isTrue);
      expect(status.isNeedsAccess, isTrue);
      expect(status.usesAllFilesSettings, isFalse);

      nextStatus = {
        'state': 'permanentlyDenied',
        'granted': false,
        'allFiles': false,
      };
      status = await service.status();
      expect(status.state, StorageAccessState.permanentlyDenied);
      expect(status.isPermanentlyDenied, isTrue);
    });

    test('legacy fallback reads granted bool when state is missing', () async {
      nextStatus = {'granted': true};
      final status = await androidService().status();
      expect(status.state, StorageAccessState.granted);

      nextStatus = {'granted': false};
      expect(
        (await androidService().status()).state,
        StorageAccessState.denied,
      );
    });

    test('channel failure reports denied', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'broken');
          });
      final status = await androidService().status();
      expect(status.state, StorageAccessState.denied);
    });
  });

  group('Android request and settings', () {
    test('allowed after request', () async {
      final service = androidService();
      nextStatus = {'state': 'granted', 'granted': true, 'allFiles': true};
      final status = await service.request();
      expect(status.state, StorageAccessState.granted);
      expect(calls.single.method, 'request');
    });

    test(
      'refused request returns denied, refused for good stays denied',
      () async {
        final service = androidService();
        nextStatus = {
          'state': 'permanentlyDenied',
          'granted': false,
          'allFiles': false,
        };
        final status = await service.request();
        expect(status.state, StorageAccessState.permanentlyDenied);
        expect(status.isNeedsAccess, isTrue);

        await service.openAppSettings();
        expect(calls.last.method, 'openAppSettings');

        await service.openNotificationSettings();
        expect(calls.last.method, 'openNotificationSettings');
      },
    );
  });

  group('protected folders', () {
    test('Android data and obb are rejected', () async {
      final service = androidService();
      expect(
        await service.protectedFolderName('/storage/emulated/0/Android/data'),
        'Android/data',
      );
      expect(
        await service.protectedFolderName(
          '/storage/emulated/0/Android/obb/com.example',
        ),
        'Android/obb',
      );
      expect(
        await service.protectedFolderName(
          '/storage/emulated/0/Android/data/org.syncter.app/files',
        ),
        'Android/data',
      );
      expect(
        await service.protectedFolderName('/storage/emulated/0/DCIM/Camera'),
        isNull,
      );
      expect(
        await service.protectedFolderName(
          '/storage/emulated/0/Android/datastore',
        ),
        isNull,
      );
      expect(
        await service.isProtectedFolder('/storage/emulated/0/Android/obb'),
        isTrue,
      );
    });

    test('native check result wins when present', () async {
      protectedName = 'Android/data';
      final service = androidService();
      expect(
        await service.protectedFolderName('/mnt/user/0/Android/data'),
        'Android/data',
      );
      expect(calls.single.method, 'isProtectedFolder');
      expect(calls.single.arguments, {'path': '/mnt/user/0/Android/data'});
    });

    test('local fallback still applies', () async {
      final service = StorageAccessService(
        channel: const MethodChannel('org.syncter/missing_storage_channel'),
        platform: TargetPlatform.android,
      );
      expect(
        await service.protectedFolderName('/storage/emulated/0/Android/obb'),
        'Android/obb',
      );
    });
  });
}
