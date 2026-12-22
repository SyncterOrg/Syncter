import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/drive/application/drive_controller.dart';
import 'package:syncter/src/features/drive/domain/drive_desktop.dart';
import 'package:syncter/src/features/drive/domain/drive_models.dart';
import 'package:syncter/src/features/drive/data/drive_service.dart';
import 'package:syncter/src/features/drive/presentation/drive_settings_section.dart';

import '../../support/text_fit.dart';

const _address = 'http://127.0.0.1:52817';
const _secret =
    'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

class FakeDriveService implements DriveService {
  FakeDriveService({
    this.initial = const DriveStatus.off(),
    this.started = const DriveStatus(
      enabled: true,
      serving: true,
      waiting: false,
      port: 52817,
      portChanged: false,
      address: _address,
    ),
    this.mountResult = const DriveMountResult(
      method: 'finder',
      address: _address,
      addressHasSecret: false,
    ),
    this.limit = const DriveWindowsLimit(limitBytes: 52428800, fixed: false),
    this.fixResult = DriveFixResult.done,
    this.failures = const {},
  });

  DriveStatus initial;
  final DriveStatus started;
  DriveMountResult mountResult;
  DriveWindowsLimit limit;
  DriveFixResult fixResult;

  /// Method name -> engine error code thrown for that call.
  final Map<String, String> failures;
  final List<String> calls = [];

  /// The drive as it is after a start that failed.
  DriveStatus? afterFailedStart;

  void _record(String method) {
    calls.add(method);
    final code = failures[method];
    if (code != null) throw DriveException(code);
  }

  @override
  Future<DriveStatus> status() async {
    _record('status');
    return initial;
  }

  @override
  Future<DriveStatus> start() async {
    if (failures.containsKey('start')) initial = afterFailedStart ?? initial;
    _record('start');
    initial = started;
    return started;
  }

  @override
  Future<DriveStatus> stop() async {
    _record('stop');
    initial = const DriveStatus.off();
    return initial;
  }

  @override
  Future<DriveStatus> rename(String name) async {
    _record('rename');
    final old = initial;
    initial = DriveStatus(
      enabled: old.enabled,
      serving: old.serving,
      waiting: old.waiting,
      port: old.port,
      portChanged: old.portChanged,
      name: name,
      address: old.address,
      unreadableCount: old.unreadableCount,
    );
    return initial;
  }

  @override
  Future<DriveMountResult> mount() async {
    _record('mount');
    return mountResult;
  }

  @override
  Future<DriveWindowsLimit> windowsLimit() async {
    _record('windowsLimit');
    return limit;
  }

  @override
  Future<DriveFixResult> windowsLimitFix() async {
    _record('windowsLimitFix');
    if (fixResult == DriveFixResult.done) {
      limit = const DriveWindowsLimit(limitBytes: 4294967295, fixed: true);
    }
    return fixResult;
  }
}

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is ToneButton && w.label == label);

Future<List<String>> _pumpDrive(
  WidgetTester tester, {
  required FakeDriveService service,
  required DriveDesktop desktop,
  ProviderContainer? container,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final clipboard = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container:
          container ??
          ProviderContainer(
            overrides: [
              driveServiceProvider.overrideWithValue(service),
              driveDesktopProvider.overrideWithValue(desktop),
            ],
          ),
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        home: const ToneToastScope(
          tabBar: false,
          pillVisible: false,
          child: Scaffold(
            body: SingleChildScrollView(child: DriveSettingsSection()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return clipboard;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await loadToneTestFonts();
  });

  group('Settings → Drive (macOS)', () {
    testWidgets('off: switch off, no address, no open button', (tester) async {
      final service = FakeDriveService();
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      expect(find.text('NETWORK DRIVE'), findsOneWidget);
      expect(
        find.text('Off. Turn on to open Syncter places in Finder or Explorer.'),
        findsOneWidget,
      );
      expect(
        find.text('Only this computer can reach the drive.'),
        findsOneWidget,
      );
      expect(find.text('Address'), findsNothing);
      expect(_button('Open in Finder'), findsNothing);
    });

    testWidgets('turning on shows the address, folders and open button', (
      tester,
    ) async {
      final service = FakeDriveService();
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      await tester.tap(find.text('Show Syncter as a drive'));
      await tester.pump();
      await tester.pump();

      expect(service.calls, contains('start'));
      expect(find.text(_address), findsOneWidget);
      expect(find.text('Address'), findsOneWidget);
      expect(find.text('IN THE DRIVE'), findsOneWidget);
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Sync pairs'), findsOneWidget);
      expect(
        find.text('Read-only. One dated folder per snapshot, plus Latest.'),
        findsOneWidget,
      );
      expect(_button('Open in Finder'), findsOneWidget);
      expect(
        find.text(
          'Only this computer can reach it. Each session gets a new token.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('copy puts the plain address on the clipboard', (tester) async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
      );
      final clipboard = await _pumpDrive(
        tester,
        service: service,
        desktop: DriveDesktop.macos,
      );

      await tester.tap(_button('Copy'));
      await tester.pump();

      expect(clipboard, [_address]);
      expect(service.calls, isNot(contains('mount')));
    });

    testWidgets('open calls mount', (tester) async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
      );
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      await tester.tap(_button('Open in Finder'));
      await tester.pump();

      expect(service.calls, contains('mount'));
    });

    for (final code in [
      'DRIVE_OFF',
      'DRIVE_NOT_SERVING',
      'SECRET_UNAVAILABLE',
      'PORT_UNAVAILABLE',
      'MOUNT_FAILED',
      'MOUNT_UNSUPPORTED',
      'STORE_ERROR',
      'TRASH_FAILED',
    ]) {
      testWidgets('error $code shows its message and no secret', (
        tester,
      ) async {
        final service = FakeDriveService(failures: {'start': code});
        await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

        await tester.tap(find.text('Show Syncter as a drive'));
        await tester.pump();
        await tester.pump();

        expect(find.text(driveErrorMessage(code)), findsOneWidget);
        expect(find.text(_address), findsNothing);
        expect(find.textContaining(_secret), findsNothing);
      });
    }
  });

  group('a drive that is on but not running', () {
    DriveStatus on({
      bool serving = false,
      bool portChanged = false,
      String? lastError,
      int unreadable = 0,
    }) => DriveStatus(
      enabled: true,
      serving: serving,
      waiting: !serving,
      port: 52817,
      portChanged: portChanged,
      address: _address,
      lastError: lastError,
      unreadableCount: unreadable,
    );

    for (final (unreadable, line) in [
      (1, "1 backup version can't be read, so the drive doesn't show it."),
      (4, "4 backup versions can't be read, so the drive doesn't show them."),
    ]) {
      testWidgets('versions the drive leaves out are counted: $unreadable', (
        tester,
      ) async {
        final service = FakeDriveService(
          initial: on(serving: true, unreadable: unreadable),
        );
        await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);
        expect(find.text(line), findsOneWidget);
      });
    }

    testWidgets('says so, offers no open, and follows the engine', (
      tester,
    ) async {
      final service = FakeDriveService(initial: on());
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      expect(find.text('On, but not running in this app yet.'), findsOneWidget);
      expect(find.text('On. Stays up while Syncter runs.'), findsNothing);
      expect(
        tester.widget<ToneButton>(_button('Open in Finder')).onPressed,
        isNull,
      );

      service.initial = on(serving: true);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('On. Stays up while Syncter runs.'), findsOneWidget);
      expect(
        tester.widget<ToneButton>(_button('Open in Finder')).onPressed,
        isNotNull,
      );

      // A running drive is not asked again and again.
      final reads = service.calls.length;
      await tester.pump(const Duration(seconds: 30));
      expect(service.calls, hasLength(reads));
    });

    testWidgets('a start that failed shows the switch as the engine saved it', (
      tester,
    ) async {
      final service = FakeDriveService(failures: {'start': 'PORT_UNAVAILABLE'})
        ..afterFailedStart = on(lastError: 'no free loopback port');
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      await tester.tap(find.text('Show Syncter as a drive'));
      await tester.pump();
      await tester.pump();

      expect(find.text(driveErrorMessage('PORT_UNAVAILABLE')), findsOneWidget);
      expect(
        find.text("On, but it couldn't start. Turn it off and on again."),
        findsOneWidget,
      );
      expect(find.textContaining('loopback port'), findsNothing);

      await tester.tap(find.text('Show Syncter as a drive'));
      await tester.pump();
      await tester.pump();
      expect(service.calls, contains('stop'));
    });

    testWidgets('a new address is pointed out', (tester) async {
      final service = FakeDriveService(
        initial: on(serving: true, portChanged: true),
      );
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);
      expect(
        find.text(
          'This address is new. If the drive went missing, open it again.',
        ),
        findsOneWidget,
      );
    });
  });

  group('Windows size limit', () {
    testWidgets('notice shows, fix succeeds and the notice turns green', (
      tester,
    ) async {
      final service = FakeDriveService();
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.windows);

      expect(find.text('This file is over 50 MB'), findsOneWidget);
      expect(_button('Fix the limit'), findsOneWidget);

      await tester.tap(_button('Fix the limit'));
      await tester.pump();
      await tester.pump();

      expect(service.calls, contains('windowsLimitFix'));
      expect(find.text('This file is over 50 MB'), findsNothing);
      expect(find.text('Limit raised to 4 GB'), findsOneWidget);
      expect(
        find.text('WebClient restarted. Large files open from the drive now.'),
        findsOneWidget,
      );
    });

    for (final result in [DriveFixResult.cancelled, DriveFixResult.failed]) {
      testWidgets('fix ${result.name} shows the refused notice', (
        tester,
      ) async {
        final service = FakeDriveService(fixResult: result);
        await _pumpDrive(
          tester,
          service: service,
          desktop: DriveDesktop.windows,
        );

        await tester.tap(_button('Fix the limit'));
        await tester.pump();
        await tester.pump();

        expect(find.text("Couldn't raise the limit"), findsOneWidget);
        expect(
          find.text(
            "Windows didn't change the limit. Open files in Syncter instead.",
          ),
          findsOneWidget,
        );
        expect(_button('Try again'), findsOneWidget);
        expect(find.text('This file is over 50 MB'), findsNothing);
      });
    }

    testWidgets('no notice once the limit is already fixed', (tester) async {
      final service = FakeDriveService(
        limit: const DriveWindowsLimit(limitBytes: 4294967295, fixed: true),
      );
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.windows);

      expect(find.text('This file is over 50 MB'), findsNothing);
      expect(find.text('NETWORK DRIVE'), findsOneWidget);
    });
  });

  group('Linux desktops', () {
    testWidgets('GNOME opens the drive from the file manager button', (
      tester,
    ) async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
      );
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.gnome);

      expect(_button('Open in file manager'), findsOneWidget);
      expect(
        find.text(
          "This address contains the drive's password. Anyone who has it can "
          'open the drive until you turn it off.',
        ),
        findsNothing,
      );
    });

    testWidgets('other desktop: no open button, password caption shown', (
      tester,
    ) async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
      );
      await _pumpDrive(
        tester,
        service: service,
        desktop: DriveDesktop.linuxOther,
      );

      expect(_button('Open in file manager'), findsNothing);
      expect(_button('Copy'), findsOneWidget);
      expect(
        find.text(
          "This address contains the drive's password. Anyone who has it can "
          'open the drive until you turn it off.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('other desktop copy carries the password, state keeps none', (
      tester,
    ) async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
        mountResult: const DriveMountResult(
          method: 'address',
          address: 'http://syncter:$_secret@127.0.0.1:52817/',
          addressHasSecret: true,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          driveServiceProvider.overrideWithValue(service),
          driveDesktopProvider.overrideWithValue(DriveDesktop.linuxOther),
        ],
      );
      addTearDown(container.dispose);

      final clipboard = await _pumpDrive(
        tester,
        service: service,
        desktop: DriveDesktop.linuxOther,
        container: container,
      );

      await tester.tap(_button('Copy'));
      await tester.pump();
      await tester.pump();

      expect(clipboard, ['http://syncter:$_secret@127.0.0.1:52817/']);
      final state = container.read(driveControllerProvider).requireValue;
      expect(state.status.address, _address);
      expect(state.status.address, isNot(contains(_secret)));
      expect(state.status.lastError ?? '', isNot(contains(_secret)));
      expect(state.error, isNull);
    });
  });

  testWidgets('web and phones show no drive row', (tester) async {
    final service = FakeDriveService();
    await _pumpDrive(tester, service: service, desktop: DriveDesktop.none);

    expect(find.text('NETWORK DRIVE'), findsNothing);
    expect(service.calls, isEmpty);
  });

  group('Drive name', () {
    const named = DriveStatus(
      enabled: true,
      serving: true,
      waiting: false,
      port: 52817,
      portChanged: false,
      name: 'Work files',
      address: _address,
    );

    testWidgets('the row shows the current drive name when on', (tester) async {
      final service = FakeDriveService(initial: named);
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      expect(find.text('Drive name'), findsOneWidget);
      expect(find.text('Work files'), findsOneWidget);
    });

    testWidgets('the row is hidden when the drive is off', (tester) async {
      final service = FakeDriveService();
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      expect(find.text('Drive name'), findsNothing);
    });

    testWidgets('empty or unchanged name cannot be saved', (tester) async {
      final service = FakeDriveService(initial: named);
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      await tester.tap(find.text('Drive name'));
      await tester.pumpAndSettle();
      final save = find.byKey(DriveKeys.renameSave);
      expect(tester.widget<ToneButton>(save).onPressed, isNull);

      await tester.enterText(find.byKey(DriveKeys.renameName), '   ');
      await tester.pump();
      expect(tester.widget<ToneButton>(save).onPressed, isNull);
      expect(service.calls, isNot(contains('rename')));
    });

    testWidgets('saving calls the service and the row updates', (tester) async {
      final service = FakeDriveService(initial: named);
      await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

      await tester.tap(find.text('Drive name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(DriveKeys.renameName), ' Archive ');
      await tester.pump();
      await tester.tap(find.byKey(DriveKeys.renameSave));
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(service.calls, contains('rename'));
      expect(service.initial.name, 'Archive');
      expect(find.text('Work files'), findsNothing);
      expect(find.text('Archive'), findsOneWidget);
      expect(
        find.text('Saved. The new name shows the next time the drive starts.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'an engine refusal shows its message and keeps the sheet open',
      (tester) async {
        final service = FakeDriveService(
          initial: named,
          failures: {'rename': 'DRIVE_NAME_RESERVED'},
        );
        await _pumpDrive(tester, service: service, desktop: DriveDesktop.macos);

        await tester.tap(find.text('Drive name'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(DriveKeys.renameName), 'Connections');
        await tester.pump();
        await tester.tap(find.byKey(DriveKeys.renameSave));
        await tester.pumpAndSettle();

        expect(
          find.text(driveErrorMessage('DRIVE_NAME_RESERVED')),
          findsOneWidget,
        );
        expect(find.byKey(DriveKeys.renameName), findsOneWidget);
        expect(service.initial.name, 'Work files');
      },
    );
  });

  group('DriveController.rename', () {
    test('calls the service and keeps the saved name in state', () async {
      final service = FakeDriveService(
        initial: const DriveStatus(
          enabled: true,
          serving: true,
          waiting: false,
          port: 52817,
          portChanged: false,
          address: _address,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          driveServiceProvider.overrideWithValue(service),
          driveDesktopProvider.overrideWithValue(DriveDesktop.macos),
        ],
      );
      addTearDown(container.dispose);
      await container.read(driveControllerProvider.future);

      final error = await container
          .read(driveControllerProvider.notifier)
          .rename('Archive');

      expect(error, isNull);
      expect(service.calls, contains('rename'));
      expect(
        container.read(driveControllerProvider).requireValue.status.name,
        'Archive',
      );
    });

    test('returns the message for an engine refusal', () async {
      final service = FakeDriveService(failures: {'rename': 'DRIVE_NAME_EDGE'});
      final container = ProviderContainer(
        overrides: [
          driveServiceProvider.overrideWithValue(service),
          driveDesktopProvider.overrideWithValue(DriveDesktop.macos),
        ],
      );
      addTearDown(container.dispose);
      await container.read(driveControllerProvider.future);

      final error = await container
          .read(driveControllerProvider.notifier)
          .rename('.x');

      expect(error, driveErrorMessage('DRIVE_NAME_EDGE'));
      expect(
        container.read(driveControllerProvider).requireValue.status.name,
        'Syncter',
      );
    });
  });
}
