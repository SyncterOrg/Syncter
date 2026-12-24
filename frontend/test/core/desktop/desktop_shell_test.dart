import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/desktop/desktop_ports.dart';
import 'package:syncter/src/core/desktop/desktop_preferences.dart';
import 'package:syncter/src/core/desktop/desktop_shell.dart';
import 'package:syncter/src/core/desktop/tray_menu_model.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';

class _FakeWindow implements DesktopWindowPort {
  bool visible = true;
  bool taskbar = true;
  bool dock = true;
  int shows = 0;
  int hides = 0;
  int minimizes = 0;
  void Function()? closeHandler;
  void Function(List<String>)? secondHandler;

  @override
  bool get isVisible => visible;
  @override
  set onCloseRequested(void Function()? handler) => closeHandler = handler;
  @override
  set onSecondInstance(void Function(List<String>)? handler) =>
      secondHandler = handler;
  @override
  void show() {
    shows++;
    visible = true;
  }

  @override
  void hide() {
    hides++;
    visible = false;
  }

  @override
  void minimize() => minimizes++;

  @override
  void setTaskbarVisible(bool value) => taskbar = value;
  @override
  void setDockIconVisible(bool value) => dock = value;
  @override
  void dispose() {}
}

class _FakeTray implements DesktopTrayPort {
  _FakeTray({this.supported = true});

  final bool supported;
  bool fails = false;
  VoidCallback? primaryClick;
  final List<String> shownIcons = [];
  final List<String> actionsRunFromMenu = [];
  int menuBuilds = 0;
  final List<(String, String)> statusLabels = [];
  final List<String> tooltips = [];
  final List<String?> titles = [];
  bool destroyed = false;
  void Function(TrayActionKind, String?)? onAction;

  @override
  bool get isSupported => supported;
  @override
  set onPrimaryClick(VoidCallback? handler) => primaryClick = handler;
  @override
  Future<void> show(String iconPath) async {
    if (fails) throw StateError('no tray');
    shownIcons.add(iconPath);
  }

  @override
  Future<void> setToolTip(String text) async => tooltips.add(text);
  @override
  Future<void> setTitle(String? text) async => titles.add(text);
  @override
  Future<void> setMenu(
    List<TrayMenuEntry> entries,
    void Function(TrayActionKind action, String? targetId) handler,
  ) async {
    menuBuilds++;
    onAction = handler;
  }

  @override
  Future<void> setStatusLabels(String status, String detail) async {
    statusLabels.add((status, detail));
  }

  @override
  Future<void> destroy() async => destroyed = true;
}

class _FakeLoginItem implements LoginItemPort {
  _FakeLoginItem({
    this.supported = true,
    this.enabled = false,
    this.approved = true,
  });

  final bool supported;
  // False models macOS holding the item until the user approves it.
  final bool approved;
  bool? enabled;
  List<String> arguments = const [];
  int enables = 0;
  int disables = 0;

  @override
  bool get isSupported => supported;
  @override
  void configure(String executablePath, List<String> arguments) {
    this.arguments = arguments;
  }

  @override
  bool? get isEnabled => enabled;
  @override
  bool enable() {
    enables++;
    if (!approved) return false;
    enabled = true;
    return true;
  }

  @override
  bool disable() {
    disables++;
    enabled = false;
    return false;
  }
}

class _FakeHost implements DesktopShellHost {
  RunningWork? work;
  bool confirmAnswer = true;
  Completer<bool>? confirmLater;
  bool noticePosted = true;
  bool saveFails = false;
  int confirms = 0;
  final List<String> exitSteps = [];
  int stops = 0;
  int exits = 0;
  final List<DesktopPreferences> saved = [];
  final List<TrayActionKind> navigations = [];
  final List<(String, String)> notices = [];
  final List<String> schedulerCalls = [];

  @override
  Future<void> savePreferences(DesktopPreferences preferences) async {
    if (saveFails) throw StateError('database is locked');
    saved.add(preferences);
  }

  @override
  RunningWork? runningWork() => work;

  @override
  Future<bool> confirmQuit(RunningWork work) async {
    confirms++;
    return confirmLater?.future ?? confirmAnswer;
  }

  @override
  Future<void> finishWaitingActions() async => exitSteps.add('actions');

  @override
  Future<void> stopScheduler() async {
    exitSteps.add('scheduler');
    stops++;
  }

  @override
  Future<void> exitApp() async {
    exitSteps.add('exit');
    exits++;
  }

  @override
  void navigate(TrayActionKind destination) => navigations.add(destination);

  @override
  Future<bool> showCloseNotice({
    required String title,
    required String body,
  }) async {
    if (noticePosted) notices.add((title, body));
    return noticePosted;
  }

  @override
  Future<void> pauseAll() async => schedulerCalls.add('pauseAll');
  @override
  Future<void> resumeAll() async => schedulerCalls.add('resumeAll');
  @override
  Future<void> pauseJob(String jobId) async =>
      schedulerCalls.add('pause:$jobId');
  @override
  Future<void> cancelJob(String jobId) async =>
      schedulerCalls.add('cancel:$jobId');
}

SchedulerState _scheduler({SchedulerActive? active, bool locked = false}) {
  return SchedulerState(
    running: true,
    lease: 'held',
    vault: locked
        ? const SchedulerVaultState(unlocked: false, reason: 'vault_locked')
        : const SchedulerVaultState(unlocked: true, reason: ''),
    active: active,
    queued: const [],
    paused: const [],
    permissionBlocked: false,
    lastError: '',
  );
}

SchedulerActive _backup({bool paused = false, double progress = 0.62}) =>
    SchedulerActive(
      kind: 'backup',
      jobId: 'job-7',
      pairId: '',
      repositoryId: 'repo',
      title: 'MacBook Pro',
      status: paused ? 'paused' : 'active',
      progress: progress,
      filesDone: 0,
      filesTotal: 0,
      bytesDone: 0,
      bytesTotal: 0,
      paused: paused,
    );

class _Harness {
  _Harness({
    DesktopPlatform platform = DesktopPlatform.macos,
    bool trayAvailable = true,
    _FakeLoginItem? loginItem,
  }) : window = _FakeWindow(),
       tray = _FakeTray(supported: trayAvailable),
       loginItem = loginItem ?? _FakeLoginItem(),
       host = _FakeHost() {
    shell = DesktopShell(
      window: window,
      tray: tray,
      loginItem: this.loginItem,
      host: host,
      platform: platform,
    );
  }

  final _FakeWindow window;
  final _FakeTray tray;
  final _FakeLoginItem loginItem;
  final _FakeHost host;
  late final DesktopShell shell;

  Future<void> start({
    DesktopPreferences loaded = const DesktopPreferences(),
    bool startedAtLogin = false,
    bool registerLoginItem = true,
  }) {
    return shell.start(
      loaded: loaded,
      startedAtLogin: startedAtLogin,
      executablePath: '/apps/Syncter',
      iconPath: 'assets/brand/tray-icon.png',
      registerLoginItem: registerLoginItem,
    );
  }
}

void main() {
  group('start', () {
    test('registers the login item with the start-at-login argument', () async {
      final h = _Harness();
      await h.start();

      expect(h.loginItem.arguments, ['--started-at-login']);
      expect(h.loginItem.enables, 1);
      expect(h.tray.shownIcons, ['assets/brand/tray-icon.png']);
      expect(h.tray.menuBuilds, 1);
    });

    test('a login start hides the window and the Dock icon', () async {
      final h = _Harness();
      await h.start(startedAtLogin: true);

      expect(h.window.visible, isFalse);
      expect(h.window.hides, 1);
      expect(h.window.dock, isFalse);
      expect(h.shell.startedAtLogin, isTrue);
    });

    test('without a tray nothing is shown and the window stays', () async {
      final h = _Harness(trayAvailable: false);
      await h.start();

      expect(h.tray.shownIcons, isEmpty);
      expect(h.shell.trayShown, isFalse);
    });

    test('a login start without an icon to click shows the window', () async {
      final h = _Harness()
        ..tray.fails = true
        ..window.visible = false;
      await h.start(startedAtLogin: true);

      expect(h.window.visible, isTrue);
      expect(h.window.dock, isTrue);
    });

    test('a login start on Linux without a tray stays hidden', () async {
      final h = _Harness(platform: DesktopPlatform.linux, trayAvailable: false);
      await h.start(startedAtLogin: true);

      expect(h.window.visible, isFalse);
    });

    test('a development build leaves the login item alone', () async {
      final h = _Harness();
      await h.start(registerLoginItem: false);

      expect(h.loginItem.enables, 0);
      expect(h.loginItem.disables, 0);
      expect(h.shell.loginItemStatus(), LoginItemStatus.off);
    });

    test('a login item switched off in the system stays off', () async {
      final h = _Harness(
        platform: DesktopPlatform.windows,
        loginItem: _FakeLoginItem(enabled: false),
      );
      await h.start(
        loaded: const DesktopPreferences(loginItemRegistered: true),
      );

      expect(h.loginItem.enables, 0);
      expect(h.shell.loginItemStatus(), LoginItemStatus.turnedOffByOs);
    });

    test('a login item that is on gets the path of this app', () async {
      final h = _Harness(loginItem: _FakeLoginItem(enabled: true));
      await h.start(
        loaded: const DesktopPreferences(loginItemRegistered: true),
      );

      expect(h.loginItem.enables, 1);
    });

    test('with login start off the login item is removed', () async {
      final h = _Harness(loginItem: _FakeLoginItem(enabled: true));
      await h.start(loaded: const DesktopPreferences(startAtLogin: false));

      expect(h.loginItem.disables, 1);
      expect(h.loginItem.enabled, isFalse);
    });
  });

  group('closing the window', () {
    test(
      'with Keep running on the window hides and the notice shows once',
      () async {
        final h = _Harness();
        await h.start();

        h.window.closeHandler!.call();
        await pumpEventQueue();
        expect(h.window.visible, isFalse);
        expect(h.host.notices, hasLength(1));
        expect(h.host.notices.single.$1, 'Syncter is still running');
        expect(h.host.exits, 0);
        expect(h.host.stops, 0);

        h.window.closeHandler!.call();
        await pumpEventQueue();
        expect(h.host.notices, hasLength(1));
        expect(h.host.saved.last.closeNoticeShown, isTrue);
      },
    );

    test('a notice that could not be shown is tried again', () async {
      final h = _Harness()..host.noticePosted = false;
      await h.start();

      h.window.closeHandler!.call();
      await pumpEventQueue();
      expect(h.shell.preferences.value.closeNoticeShown, isFalse);

      h.host.noticePosted = true;
      h.window.closeHandler!.call();
      await pumpEventQueue();
      expect(h.host.notices, hasLength(1));
      expect(h.shell.preferences.value.closeNoticeShown, isTrue);
    });

    test('without an icon the window is minimised, not hidden', () async {
      final h = _Harness()..tray.fails = true;
      await h.start();

      h.window.closeHandler!.call();
      await pumpEventQueue();
      expect(h.window.hides, 0);
      expect(h.window.minimizes, 1);
      expect(h.window.dock, isTrue);
      expect(h.host.exits, 0);
      expect(h.host.notices, isEmpty);
    });

    test('a switch that cannot be saved still applies', () async {
      final h = _Harness();
      await h.start();
      h.host.saveFails = true;

      await h.shell.setKeepRunning(false);
      expect(h.shell.preferences.value.keepRunning, isFalse);
    });

    test(
      'with Keep running off closing quits when idle, without a question',
      () async {
        final h = _Harness();
        await h.start(loaded: const DesktopPreferences(keepRunning: false));

        h.window.closeHandler!.call();
        await pumpEventQueue();

        expect(h.host.confirms, 0);
        expect(h.host.stops, 1);
        expect(h.host.exits, 1);
        expect(h.host.notices, isEmpty);
      },
    );

    test(
      'quit with a backup running asks, and Keep running keeps it',
      () async {
        final h = _Harness();
        await h.start(loaded: const DesktopPreferences(keepRunning: false));
        h.host.work = const RunningWork(
          headline: 'A backup is running',
          body: 'MacBook Pro is at 62%.',
        );
        h.host.confirmAnswer = false;

        await h.shell.quit();

        expect(h.host.confirms, 1);
        expect(h.host.stops, 0);
        expect(h.host.exits, 0);
      },
    );

    test(
      'quit with a backup running and Quit anyway stops, then exits',
      () async {
        final h = _Harness();
        await h.start(loaded: const DesktopPreferences(keepRunning: false));
        h.host.work = const RunningWork(
          headline: 'A backup is running',
          body: 'MacBook Pro is at 62%.',
        );

        await h.shell.quit();

        expect(h.host.confirms, 1);
        expect(h.host.stops, 1);
        expect(h.tray.destroyed, isTrue);
        expect(h.host.exits, 1);
      },
    );

    test('Quit from the tray shows the window with the question', () async {
      final h = _Harness();
      await h.start(startedAtLogin: true);
      h.host
        ..work = const RunningWork(headline: 'A backup is running', body: 'x')
        ..confirmLater = Completer<bool>();

      h.tray.onAction!(TrayActionKind.quit, null);
      await pumpEventQueue();
      expect(h.host.confirms, 1);
      expect(h.window.visible, isTrue);
      expect(h.window.dock, isTrue);

      h.host.confirmLater!.complete(false);
      await pumpEventQueue();
      expect(h.host.exits, 0);
    });

    test('two exit requests share one question', () async {
      final h = _Harness();
      await h.start();
      h.host
        ..work = const RunningWork(headline: 'A backup is running', body: 'x')
        ..confirmLater = Completer<bool>();

      final first = h.shell.allowExit();
      final second = h.shell.allowExit();
      final quit = h.shell.quit();
      await pumpEventQueue();
      expect(h.host.confirms, 1);

      h.host.confirmLater!.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      await quit;
      expect(h.host.exits, 1);
      expect(h.host.stops, 1);
    });

    test('actions that wait behind Undo run before the app exits', () async {
      final h = _Harness();
      await h.start();

      await h.shell.quit();
      expect(h.host.exitSteps, ['actions', 'scheduler', 'exit']);
    });

    test(
      'the app exit request uses the same answer and is not asked twice',
      () async {
        final h = _Harness();
        await h.start();
        h.host.work = const RunningWork(
          headline: 'A folder sync is running',
          body: 'x',
        );

        expect(await h.shell.allowExit(), isTrue);
        expect(await h.shell.allowExit(), isTrue);
        expect(h.host.confirms, 1);
        expect(h.host.stops, 1);
      },
    );

    test(
      'an exit request declined by the user keeps the scheduler running',
      () async {
        final h = _Harness();
        await h.start();
        h.host.work = const RunningWork(
          headline: 'A cleanup is running',
          body: 'x',
        );
        h.host.confirmAnswer = false;

        expect(await h.shell.allowExit(), isFalse);
        expect(h.host.stops, 0);
      },
    );

    test('a paused job does not count as running work', () {
      final work = runningWorkFromScheduler(
        _scheduler(active: _backup(paused: true)),
      );
      expect(work, isNull);
    });
  });

  group('closeNoticeCopy', () {
    test('macOS uses the menu bar', () {
      final copy = closeNoticeCopy(
        platform: DesktopPlatform.macos,
        trayAvailable: true,
      );
      expect(copy.title, 'Syncter is still running');
      expect(copy.body, 'It stays in the menu bar and backs up on schedule.');
    });

    test('Windows and Linux with a tray use the notification area', () {
      final copy = closeNoticeCopy(
        platform: DesktopPlatform.windows,
        trayAvailable: true,
      );
      expect(copy.title, 'Syncter is still running in the notification area');
    });

    test('Linux without a tray says to open it from the app menu', () {
      final copy = closeNoticeCopy(
        platform: DesktopPlatform.linux,
        trayAvailable: false,
      );
      expect(copy.title, 'Syncter is still running');
      expect(
        copy.body,
        'Open Syncter again from the app menu. This desktop has no tray.',
      );
    });
  });

  group('start at login state', () {
    test('greyed and off while Keep running is off', () async {
      final h = _Harness();
      await h.start(loaded: const DesktopPreferences(keepRunning: false));
      expect(h.shell.loginItemStatus(), LoginItemStatus.disabledByKeepRunning);
    });

    test('on when the OS registration is enabled', () async {
      final h = _Harness(loginItem: _FakeLoginItem(enabled: true));
      await h.start();
      expect(h.shell.loginItemStatus(), LoginItemStatus.on);
    });

    test('macOS holds an unapproved item for approval', () async {
      final h = _Harness(loginItem: _FakeLoginItem(approved: false));
      await h.start();
      expect(h.shell.loginItemStatus(), LoginItemStatus.needsApproval);
    });

    test('Windows reports a Task Manager switch-off', () async {
      final h = _Harness(
        platform: DesktopPlatform.windows,
        loginItem: _FakeLoginItem(approved: false),
      );
      await h.start();
      expect(h.shell.loginItemStatus(), LoginItemStatus.turnedOffByOs);
    });

    test('Linux reads a removed entry as off', () async {
      final h = _Harness(
        platform: DesktopPlatform.linux,
        loginItem: _FakeLoginItem(enabled: false),
      );
      await h.start(
        loaded: const DesktopPreferences(loginItemRegistered: true),
      );
      expect(h.shell.loginItemStatus(), LoginItemStatus.off);

      await h.shell.setStartAtLogin(true);
      expect(h.shell.loginItemStatus(), LoginItemStatus.on);
    });

    test('an unsupported system reads unsupported', () async {
      final h = _Harness(loginItem: _FakeLoginItem(supported: false));
      await h.start();
      expect(h.shell.loginItemStatus(), LoginItemStatus.unsupported);
    });

    test(
      'turning Keep running off removes the login item, on again restores it',
      () async {
        final h = _Harness();
        await h.start();
        expect(h.loginItem.enabled, isTrue);

        await h.shell.setKeepRunning(false);
        expect(h.loginItem.enabled, isFalse);
        expect(h.host.saved.last.keepRunning, isFalse);

        await h.shell.setKeepRunning(true);
        expect(h.loginItem.enabled, isTrue);
      },
    );
  });

  group('second launch and tray', () {
    test('a second launch brings the window forward', () async {
      final h = _Harness();
      await h.start(startedAtLogin: true);

      h.window.secondHandler!.call(['Syncter']);
      expect(h.window.visible, isTrue);
      expect(h.window.taskbar, isTrue);
    });

    test(
      'a second launch that came from login does not show the window',
      () async {
        final h = _Harness();
        await h.start(startedAtLogin: true);

        h.window.secondHandler!.call(['Syncter', '--started-at-login']);
        expect(h.window.visible, isFalse);
        // `syncter daemon` while Syncter runs.
        h.window.secondHandler!.call(['Syncter', '--hidden']);
        expect(h.window.visible, isFalse);
      },
    );

    test('a primary click on the tray opens the window', () async {
      final h = _Harness();
      await h.start(startedAtLogin: true);

      h.tray.primaryClick!.call();
      expect(h.window.visible, isTrue);
    });

    test('tray actions call the scheduler or open the screen', () async {
      final h = _Harness();
      await h.start();
      final onAction = h.tray.onAction!;

      onAction(TrayActionKind.pauseAll, null);
      onAction(TrayActionKind.cancelJob, 'job-7');
      onAction(TrayActionKind.pauseJob, 'job-8');
      onAction(TrayActionKind.openSettings, null);
      await pumpEventQueue();

      expect(h.host.schedulerCalls, [
        'pauseAll',
        'cancel:job-7',
        'pause:job-8',
      ]);
      expect(h.host.navigations, [TrayActionKind.openSettings]);
      expect(h.window.visible, isTrue);
    });

    test('a progress update relabels the menu without rebuilding it', () async {
      final h = _Harness();
      await h.start();
      h.shell.setHasBackups(true);
      await pumpEventQueue();
      final builds = h.tray.menuBuilds;

      h.shell.onSchedulerState(_scheduler(active: _backup()));
      await pumpEventQueue();
      expect(
        h.tray.menuBuilds,
        builds + 1,
        reason: 'kind changed to backing up',
      );

      h.shell.onSchedulerState(_scheduler(active: _backup(progress: 0.63)));
      await pumpEventQueue();
      expect(h.tray.menuBuilds, builds + 1);
      expect(h.tray.statusLabels.last.$1, 'Backing up MacBook Pro · 63%');
      expect(h.tray.titles.last, '63%');
    });

    test('a failed backup shows in the menu, and goes again', () async {
      final h = _Harness();
      await h.start();
      h.shell
        ..setHasBackups(true)
        ..onSchedulerState(_scheduler());
      await pumpEventQueue();

      h.shell.setFailing(const ['Photos']);
      await pumpEventQueue();
      expect(h.tray.tooltips.last, 'Syncter — A backup failed');

      h.shell.setFailing(const []);
      await pumpEventQueue();
      expect(h.tray.tooltips.last, 'Syncter');
    });

    test('a locked vault rebuilds the menu to its unlock state', () async {
      final h = _Harness();
      await h.start();
      h.shell.onSchedulerState(_scheduler(locked: true));
      await pumpEventQueue();

      expect(h.tray.tooltips.last, 'Syncter — Vault locked');
    });
  });
}
