import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/permissions/application/storage_access_controller.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/storage_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/storage_access');
  final calls = <MethodCall>[];
  Map<String, Object?> status = {'state': 'denied', 'allFiles': true};

  StorageAccessService service() =>
      StorageAccessService(channel: channel, platform: TargetPlatform.android);

  Future<void> pumpUntil(bool Function() check) async {
    for (var i = 0; i < 100 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(check(), isTrue);
  }

  setUp(() {
    calls.clear();
    status = {'state': 'denied', 'allFiles': true};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'status':
            case 'request':
              return status;
            case 'isProtectedFolder':
              return 'Android/data';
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

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [storageAccessServiceProvider.overrideWithValue(service())],
    );
    addTearDown(c.dispose);
    c.listen(storageAccessControllerProvider, (_, _) {});
    return c;
  }

  test('loads denied, asks, then becomes allowed', () async {
    final c = container();
    expect(
      (await c.read(storageAccessControllerProvider.future)).isDenied,
      isTrue,
    );
    final notifier = c.read(storageAccessControllerProvider.notifier);

    await notifier.requestAccess();
    expect(c.read(storageAccessControllerProvider).value?.isDenied, isTrue);

    status = {'state': 'granted', 'allFiles': true};
    await notifier.refreshStatus();
    expect(
      c.read(storageAccessControllerProvider).value?.state,
      StorageAccessState.granted,
    );
  });

  test('without a window the answer comes from the environment', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    Future<bool> allowed(String? value) async => (await StorageAccessService(
      channel: channel,
      platform: TargetPlatform.android,
      environment: (_) => value,
    ).status()).isAllowed;

    expect(await allowed('0'), isFalse);
    expect(await allowed('1'), isTrue);
    expect(await allowed(null), isTrue);
  });

  test('refused for good keeps permanentlyDenied state', () async {
    status = {'state': 'permanentlyDenied', 'allFiles': false};
    final c = container();
    expect(
      (await c.read(storageAccessControllerProvider.future))
          .isPermanentlyDenied,
      isTrue,
    );
    final notifier = c.read(storageAccessControllerProvider.notifier);
    await notifier.requestAccess();
    expect(
      c.read(storageAccessControllerProvider).value?.isPermanentlyDenied,
      isTrue,
    );
    await notifier.openAppSettings();
    await notifier.openNotificationSettings();
    expect(calls.where((call) => call.method == 'openAppSettings'), isNotEmpty);
    expect(
      calls.where((call) => call.method == 'openNotificationSettings'),
      isNotEmpty,
    );
  });

  test('resume refreshes and notices access taken away later', () async {
    status = {'state': 'granted', 'allFiles': true};
    final c = container();
    expect(
      (await c.read(storageAccessControllerProvider.future)).isAllowed,
      isTrue,
    );

    status = {'state': 'denied', 'allFiles': true};
    final countBefore = calls.length;
    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntil(() => calls.length > countBefore);
    await pumpUntil(
      () => c.read(storageAccessControllerProvider).value?.isDenied == true,
    );
    expect(
      c.read(storageAccessControllerProvider).value?.state,
      StorageAccessState.denied,
    );
  });

  test('protected folder check delegates', () async {
    final c = container();
    await c.read(storageAccessControllerProvider.future);
    final notifier = c.read(storageAccessControllerProvider.notifier);
    expect(
      await notifier.protectedFolderName('/storage/emulated/0/Android/data'),
      'Android/data',
    );
    expect(
      await notifier.isProtectedFolder('/storage/emulated/0/DCIM'),
      isTrue,
    );
  });

  test('dispose removes the resume listener', () async {
    status = {'state': 'granted', 'allFiles': true};
    final c = ProviderContainer(
      overrides: [storageAccessServiceProvider.overrideWithValue(service())],
    );
    c.listen(storageAccessControllerProvider, (_, _) {});
    await c.read(storageAccessControllerProvider.future);
    final before = calls.length;
    c.dispose();
    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls.length, before);
  });
}
