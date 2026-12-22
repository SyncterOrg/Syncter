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

/// The login-item row's state (plan §7.3).
enum LoginItemStatus {
  on,
  off,

  /// Greyed out while "Keep running in the menu bar" is off (decision 110).
  disabledByKeepRunning,

  /// macOS holds the item until the user approves it in Login Items.
  needsApproval,

  /// Switched off in Task Manager (Windows) or System Settings (macOS).
  turnedOffByOs,
  unsupported,
}

/// Effects the shell needs from the app: saving, the scheduler, the quit
/// question, navigation and notices. The app implements it over Riverpod.
abstract interface class DesktopShellHost {
  Future<void> savePreferences(DesktopPreferences preferences);

  /// The work a quit would interrupt, or null when none.
  RunningWork? runningWork();

  /// Asks whether to quit now. False keeps Syncter running.
  Future<bool> confirmQuit(RunningWork work);

  Future<void> stopScheduler();

  /// Closes the app, through the framework's normal exit path.
  Future<void> exitApp();

  /// Opens the screen a tray entry names. Called after the window shows.
  void navigate(TrayActionKind destination);

  Future<void> showCloseNotice({required String title, required String body});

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

  SchedulerState? _scheduler;
  bool _hasBackups = false;
  bool _trayShown = false;
  TrayMenuModel? _menu;
  bool _quitConfirmed = false;
  bool _quitting = false;
  bool _startedAtLogin = false;
  bool _disposed = false;

  bool get startedAtLogin => _startedAtLogin;
  bool get trayShown => _trayShown;

  /// Starts the desktop pieces. [executablePath] is the app binary the login
  /// item launches; [iconPath] is the tray icon asset.
  Future<void> start({
    required DesktopPreferences loaded,
    required bool startedAtLogin,
    required String executablePath,
    required String iconPath,
  }) async {
    _startedAtLogin = startedAtLogin;
    preferences.value = loaded;
    window.onCloseRequested = _onCloseRequested;
    window.onSecondInstance = _onSecondInstance;
    loginItem.configure(executablePath, const [startedAtLoginArgument]);
    _applyLoginItem();

    if (startedAtLogin) {
      window.setDockIconVisible(false);
      window.hide();
    }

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

  Future<void> setKeepRunning(bool value) =>
      _save(preferences.value.copyWith(keepRunning: value));

  Future<void> setStartAtLogin(bool value) =>
      _save(preferences.value.copyWith(startAtLogin: value));

  Future<void> _save(DesktopPreferences next) async {
    preferences.value = next;
    _applyLoginItem();
    await host.savePreferences(next);
  }

  /// The login-item row state for the current switches and the OS answer.
  LoginItemStatus loginItemStatus() {
    final prefs = preferences.value;
    if (!loginItem.isSupported) return LoginItemStatus.unsupported;
    if (!prefs.keepRunning) return LoginItemStatus.disabledByKeepRunning;
    if (!prefs.startAtLogin) return LoginItemStatus.off;
    final enabled = loginItem.isEnabled;
    if (enabled == true) return LoginItemStatus.on;
    if (platform == DesktopPlatform.macos) return LoginItemStatus.needsApproval;
    return LoginItemStatus.turnedOffByOs;
  }

  void _applyLoginItem() {
    if (!loginItem.isSupported) return;
    final prefs = preferences.value;
    if (prefs.loginItemWanted) {
      loginItem.enable();
    } else {
      loginItem.disable();
    }
  }

  void _onCloseRequested() {
    if (preferences.value.keepRunning) {
      hideWindow();
      unawaited(_showCloseNoticeOnce());
      return;
    }
    unawaited(quit());
  }

  void _onSecondInstance(List<String> arguments) {
    if (arguments.contains(startedAtLoginArgument)) return;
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
    final prefs = preferences.value;
    if (prefs.closeNoticeShown) return;
    await _save(prefs.copyWith(closeNoticeShown: true));
    final copy = closeNoticeCopy(
      platform: platform,
      trayAvailable: tray.isSupported,
    );
    await host.showCloseNotice(title: copy.title, body: copy.body);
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
  /// interrupts the scheduler, so the job resumes at the next start.
  Future<bool> allowExit() async {
    if (_quitConfirmed) return true;
    final work = host.runningWork();
    if (work != null) {
      final confirmed = await host.confirmQuit(work);
      if (!confirmed) return false;
    }
    _quitConfirmed = true;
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
    final model = buildTrayMenu(_scheduler, hasBackups: _hasBackups);
    final previous = _menu;
    try {
      if (previous == null || previous.structureKey != model.structureKey) {
        await tray.setMenu(model.entries, handleTrayAction);
      } else {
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

/// The one-time notice on the first close (BG-2 copy, decision 109 wording).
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
