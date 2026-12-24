import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ffi/scheduler.dart';
import 'desktop_ports.dart';
import 'desktop_preferences.dart';
import 'tray_menu_model.dart';

/// Where the desktop runs, for the copy that differs per system.
enum DesktopPlatform { macos, windows, linux }

/// A job the quit question names. [headline] is the question's title and
/// [body] its explanation.
@immutable
class RunningWork {
  const RunningWork({required this.headline, required this.body});

  final String headline;
  final String body;
}

/// The scheduler's running backup, folder sync or cleanup, if any. A paused
/// job does no work, so it never asks.
RunningWork? runningWorkFromScheduler(SchedulerState? state) {
  final active = state?.active;
  if (active == null || active.paused || active.status == 'paused') {
    return null;
  }
  final title = active.title.isEmpty ? 'Backup' : active.title;
  if (active.isBackup) {
    final percent = (active.progress * 100).round();
    return RunningWork(
      headline: 'A backup is running',
      body:
          '$title is at $percent%. If you quit, it stops now and goes on when '
          'you start Syncter again.',
    );
  }
  if (active.isFolderSync) {
    return RunningWork(
      headline: 'A folder sync is running',
      body:
          '$title is syncing. If you quit, it stops now and goes on when you '
          'start Syncter again.',
    );
  }
  return RunningWork(
    headline: 'A cleanup is running',
    body:
        '$title. If you quit, it stops now and goes on when you start Syncter '
        'again.',
  );
}

/// The login-item row's state.
enum LoginItemStatus {
  on,
  off,

  /// Greyed out while "Keep running in the menu bar" is off.
  disabledByKeepRunning,

  /// macOS holds the item until the user approves it in Login Items.
  needsApproval,

  /// Switched off in Task Manager (Windows).
  turnedOffByOs,
  unsupported,
}

/// Effects the shell needs from the app: saving, the scheduler, the quit
/// question, navigation and notices. The app implements it over Riverpod.
abstract interface class DesktopShellHost {
  Future<void> savePreferences(DesktopPreferences preferences);

  /// The work a quit would interrupt, or null when none.
  RunningWork? runningWork();

  /// Asks whether to quit now, in the window. False keeps Syncter running.
  Future<bool> confirmQuit(RunningWork work);

  /// Runs what still waits behind an Undo toast, such as a sign-out.
  Future<void> finishWaitingActions();

  Future<void> stopScheduler();

  /// Closes the app, through the framework's normal exit path.
  Future<void> exitApp();

  /// Opens the screen a tray entry names. Called after the window shows.
  void navigate(TrayActionKind destination);

  /// Posts the first-close notice. False when it could not be shown.
  Future<bool> showCloseNotice({required String title, required String body});

  Future<void> pauseAll();
  Future<void> resumeAll();
  Future<void> pauseJob(String jobId);
  Future<void> cancelJob(String jobId);
}

/// Owns the desktop lifecycle: the window hides instead of closing while
/// "Keep running in the menu bar" is on, the tray follows the scheduler, Quit
/// asks while work runs, and a login start opens hidden.
class DesktopShell {
  DesktopShell({
    required this.window,
    required this.tray,
    required this.loginItem,
    required this.host,
    required this.platform,
  });

  final DesktopWindowPort window;
  final DesktopTrayPort tray;
  final LoginItemPort loginItem;
  final DesktopShellHost host;
  final DesktopPlatform platform;

  /// Single source of the switches; the settings rows listen to it.
  final ValueNotifier<DesktopPreferences> preferences = ValueNotifier(
    const DesktopPreferences(),
  );

  static const startedAtLoginArgument = '--started-at-login';

  /// Launch arguments that ask for the tray only: a login start, and
  /// `syncter daemon`.
  static bool startsHidden(List<String> arguments) =>
      arguments.contains(startedAtLoginArgument) ||
      arguments.contains('--hidden');

  SchedulerState? _scheduler;
  bool _hasBackups = false;
  List<String> _failing = const [];
  bool _trayShown = false;
  TrayMenuModel? _menu;
  bool _quitConfirmed = false;
  bool _quitting = false;
  Future<bool>? _exitAnswer;
  bool _startedAtLogin = false;
  bool _disposed = false;

  bool get startedAtLogin => _startedAtLogin;
  bool get trayShown => _trayShown;

  /// Whether a hidden window can come back: from the tray icon, or on Linux
  /// by opening Syncter again from the app menu.
  bool get _canHide => _trayShown || platform == DesktopPlatform.linux;

  /// Starts the desktop pieces. [executablePath] is the app binary the login
  /// item launches; [iconPath] is the tray icon asset. [registerLoginItem] is
  /// false for development builds, which must not start at login.
  Future<void> start({
    required DesktopPreferences loaded,
    required bool startedAtLogin,
    required String executablePath,
    required String iconPath,
    bool registerLoginItem = true,
  }) async {
    _startedAtLogin = startedAtLogin;
    preferences.value = loaded;
    window.onCloseRequested = _onCloseRequested;
    window.onSecondInstance = _onSecondInstance;
    loginItem.configure(executablePath, const [startedAtLoginArgument]);
    if (registerLoginItem) await _startLoginItem();

    if (tray.isSupported) {
      tray.onPrimaryClick = _onPrimaryClick;
      try {
        await tray.show(iconPath);
        _trayShown = true;
        await _refreshTray();
      } on Object catch (error) {
        debugPrint('[DesktopShell] tray unavailable: ${error.runtimeType}');
      }
    }

    if (startedAtLogin) {
      if (_canHide) {
        hideWindow();
      } else {
        showWindow();
      }
    }
  }

  /// Called on each scheduler poll. Relabels in place unless the kind of state
  /// changed, which rebuilds the menu.
  void onSchedulerState(SchedulerState state) {
    _scheduler = state;
    unawaited(_refreshTray());
  }

  void setHasBackups(bool value) {
    if (_hasBackups == value) return;
    _hasBackups = value;
    unawaited(_refreshTray());
  }

  void setFailing(List<String> names) {
    if (listEquals(_failing, names)) return;
    _failing = names;
    unawaited(_refreshTray());
  }

  Future<void> setKeepRunning(bool value) =>
      _applySwitch(preferences.value.copyWith(keepRunning: value));

  Future<void> setStartAtLogin(bool value) =>
      _applySwitch(preferences.value.copyWith(startAtLogin: value));

  Future<void> _applySwitch(DesktopPreferences next) {
    if (next.loginItemWanted) {
      loginItem.enable();
    } else {
      loginItem.disable();
    }
    return _save(
      next.copyWith(
        loginItemRegistered: next.loginItemRegistered || next.loginItemWanted,
      ),
    );
  }

  Future<void> _save(DesktopPreferences next) async {
    preferences.value = next;
    try {
      await host.savePreferences(next);
    } on Object catch (error) {
      debugPrint('[DesktopShell] switches not saved: ${error.runtimeType}');
    }
  }

  /// The login-item row state for the current switches and the OS answer.
  LoginItemStatus loginItemStatus() {
    final prefs = preferences.value;
    if (!loginItem.isSupported) return LoginItemStatus.unsupported;
    if (!prefs.keepRunning) return LoginItemStatus.disabledByKeepRunning;
    if (!prefs.startAtLogin || !prefs.loginItemRegistered) {
      return LoginItemStatus.off;
    }
    if (loginItem.isEnabled == true) return LoginItemStatus.on;
    return switch (platform) {
      DesktopPlatform.macos => LoginItemStatus.needsApproval,
      DesktopPlatform.windows => LoginItemStatus.turnedOffByOs,
      // The entry is a file the person removed; the switch writes it again.
      DesktopPlatform.linux => LoginItemStatus.off,
    };
  }

  /// Registers the login item on the first start. Later starts only refresh
  /// the app's path in an item that is still on: one the person switched off
  /// in the system's own settings stays off.
  Future<void> _startLoginItem() async {
    if (!loginItem.isSupported) return;
    final prefs = preferences.value;
    if (!prefs.loginItemWanted) {
      if (loginItem.isEnabled != false) loginItem.disable();
    } else if (!prefs.loginItemRegistered) {
      loginItem.enable();
      await _save(prefs.copyWith(loginItemRegistered: true));
    } else if (loginItem.isEnabled == true) {
      loginItem.enable();
    }
  }

  void _onCloseRequested() {
    if (!preferences.value.keepRunning) {
      unawaited(quit());
    } else if (_canHide) {
      hideWindow();
      unawaited(_showCloseNoticeOnce());
    } else {
      // No icon to bring the window back with: it stays in the Dock or taskbar.
      window.minimize();
    }
  }

  void _onSecondInstance(List<String> arguments) {
    if (startsHidden(arguments)) return;
    showWindow();
  }

  void _onPrimaryClick() => showWindow();

  void showWindow() {
    window.setDockIconVisible(true);
    window.setTaskbarVisible(true);
    window.show();
  }

  void hideWindow() {
    window.setDockIconVisible(false);
    window.hide();
  }

  Future<void> _showCloseNoticeOnce() async {
    if (preferences.value.closeNoticeShown) return;
    final copy = closeNoticeCopy(platform: platform, trayAvailable: _trayShown);
    if (!await host.showCloseNotice(title: copy.title, body: copy.body)) return;
    await _save(preferences.value.copyWith(closeNoticeShown: true));
  }

  /// The tray's items. Each calls the scheduler or opens a screen.
  Future<void> handleTrayAction(TrayActionKind action, String? targetId) async {
    switch (action) {
      case TrayActionKind.openSyncter:
      case TrayActionKind.unlock:
        showWindow();
      case TrayActionKind.openSettings:
      case TrayActionKind.openActivity:
      case TrayActionKind.createBackup:
      case TrayActionKind.chooseFolder:
        showWindow();
        host.navigate(action);
      case TrayActionKind.backUpNow:
        // Manual backups are started from the Backup screen.
        showWindow();
        host.navigate(action);
      case TrayActionKind.pauseAll:
        await host.pauseAll();
      case TrayActionKind.resumeAll:
        await host.resumeAll();
      case TrayActionKind.pauseJob:
        if (targetId != null) await host.pauseJob(targetId);
      case TrayActionKind.cancelJob:
        if (targetId != null) await host.cancelJob(targetId);
      case TrayActionKind.quit:
        await quit();
    }
  }

  /// Whether the app may exit now. Asks first while work runs; on yes it
  /// interrupts the scheduler, so the job resumes at the next start. A second
  /// request while the question is open gets the same answer.
  Future<bool> allowExit() =>
      _exitAnswer ??= _askToExit().whenComplete(() => _exitAnswer = null);

  Future<bool> _askToExit() async {
    if (_quitConfirmed) return true;
    final work = host.runningWork();
    if (work != null) {
      // The question is asked in the window, which may be hidden.
      showWindow();
      final confirmed = await host.confirmQuit(work);
      if (!confirmed) return false;
    }
    _quitConfirmed = true;
    await host.finishWaitingActions();
    await host.stopScheduler();
    return true;
  }

  /// Quit from the tray, the window or the menu. Stops everything and exits.
  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      if (!await allowExit()) return;
      if (_trayShown) {
        _trayShown = false;
        await tray.destroy();
      }
      await host.exitApp();
    } finally {
      _quitting = false;
    }
  }

  Future<void> _refreshTray() async {
    if (_disposed || !_trayShown) return;
    final model = buildTrayMenu(
      _scheduler,
      hasBackups: _hasBackups,
      failing: _failing,
    );
    final previous = _menu;
    try {
      if (previous == null || previous.structureKey != model.structureKey) {
        await tray.setMenu(model.entries, handleTrayAction);
      } else if (previous.statusLine != model.statusLine ||
          previous.detailLine != model.detailLine) {
        await tray.setStatusLabels(model.statusLine, model.detailLine);
      }
      if (previous?.tooltip != model.tooltip) {
        await tray.setToolTip(model.tooltip);
      }
      if (previous?.percentTitle != model.percentTitle) {
        await tray.setTitle(model.percentTitle);
      }
      _menu = model;
    } on Object catch (error) {
      debugPrint('[DesktopShell] tray update failed: ${error.runtimeType}');
    }
  }

  void dispose() {
    _disposed = true;
    window.dispose();
    preferences.dispose();
  }
}

/// The one-time notice on the first close.
({String title, String body}) closeNoticeCopy({
  required DesktopPlatform platform,
  required bool trayAvailable,
}) {
  if (!trayAvailable && platform == DesktopPlatform.linux) {
    return (
      title: 'Syncter is still running',
      body: 'Open Syncter again from the app menu. This desktop has no tray.',
    );
  }
  if (platform == DesktopPlatform.macos) {
    return (
      title: 'Syncter is still running',
      body: 'It stays in the menu bar and backs up on schedule.',
    );
  }
  return (
    title: 'Syncter is still running in the notification area',
    body: 'It backs up on schedule.',
  );
}
