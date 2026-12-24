import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/activity/application/activity_jobs.dart';
import '../../features/app_lock/application/app_lock_controller.dart';
import '../../features/backup/application/backup_queue_controller.dart';
import '../../features/dashboard/application/backup_health.dart';
import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/files/application/transfer_activity.dart';
import '../database/app_database.dart';
import '../ffi/scheduler.dart';
import '../ffi/scheduler_lifecycle.dart';
import '../ffi/scheduler_state_controller.dart';
import '../ffi/scheduler_transport.dart';
import '../notifications/local_notification_service.dart';
import '../notifications/root_navigator_key.dart';
import '../platform_detection.dart';
import '../widgets/app_destination.dart';
import '../widgets/three_tab_shell.dart';
import '../widgets/tone/tone_toast.dart' show commitWaitingToasts;
import 'desktop_app_jobs.dart';
import 'desktop_native_stub.dart' if (dart.library.io) 'desktop_native_io.dart';
import 'desktop_ports.dart';
import 'desktop_preferences.dart';
import 'desktop_shell.dart';
import 'quit_question.dart';
import 'tray_menu_model.dart';

part 'desktop_shell_provider.g.dart';

/// Notification id of the first-close notice. Results use other ids.
const _closeNoticeNotificationId = 9001;

/// The tray icon asset, the app icon at 32 px.
const trayIconAsset = 'assets/brand/tray-icon.png';

@Riverpod(keepAlive: true)
DesktopPreferencesStore desktopPreferencesStore(Ref ref) {
  return DesktopPreferencesStore(ref.watch(appDatabaseProvider));
}

/// The desktop lifecycle, tray and login item. On web and mobile every port is
/// a no-op, so callers need no platform checks.
@Riverpod(keepAlive: true)
DesktopShell desktopShell(Ref ref) {
  final desktop = !kIsWeb && isDesktopPlatform();
  final shell = DesktopShell(
    window: desktop ? createNativeWindowPort() : const NoopDesktopWindowPort(),
    tray: desktop ? createNativeTrayPort() : const NoopDesktopTrayPort(),
    loginItem: desktop
        ? createNativeLoginItemPort()
        : const NoopLoginItemPort(),
    host: ProviderDesktopHost(ref),
    platform: _platformOf(defaultTargetPlatform),
  );
  ref.onDispose(shell.dispose);

  // The tray follows the scheduler, the app's own backups and the backup
  // list. The listeners live as long as the shell.
  void onWork() => shell.onSchedulerState(
    withAppBackups(
      ref.read(schedulerStateControllerProvider),
      ref.read(backupQueueControllerProvider),
    ),
  );
  ref.listen(schedulerStateControllerProvider, (_, _) => onWork());
  ref.listen(backupQueueControllerProvider, (_, _) => onWork());
  ref.listen(repositoriesProvider, (_, next) {
    final repositories = next.asData?.value;
    if (repositories != null) shell.setHasBackups(repositories.isNotEmpty);
  }, fireImmediately: true);
  if (desktop) {
    // ignore: riverpod_lint/only_use_keep_alive_inside_keep_alive, the listener keeps it.
    ref.listen(failingBackupsProvider, (_, next) {
      final names = next.asData?.value;
      if (names != null) shell.setFailing(names);
    }, fireImmediately: true);
  }
  return shell;
}

DesktopPlatform _platformOf(TargetPlatform platform) {
  return switch (platform) {
    TargetPlatform.macOS => DesktopPlatform.macos,
    TargetPlatform.windows => DesktopPlatform.windows,
    _ => DesktopPlatform.linux,
  };
}

const _desktopInstanceId = 'org.syncter.app';

/// True when this launch may run. Windows and Linux allow one running copy;
/// a second launch hands its arguments to the first and exits. macOS already
/// allows one copy per app.
bool claimDesktopInstance(List<String> args) {
  if (kIsWeb || !isDesktopPlatform()) return true;
  if (defaultTargetPlatform == TargetPlatform.macOS) return true;
  try {
    if (nativeClaimSingleInstance(_desktopInstanceId, args)) return true;
  } on Object catch (error) {
    // A second window is better than an app that does not open.
    debugPrint('[DesktopShell] single instance skipped: ${error.runtimeType}');
    return true;
  }
  nativeExitProcess();
  return false;
}

/// Whether this launch is a login start or a `syncter daemon` start, which
/// opens hidden in the tray.
bool launchedHidden(List<String> args) {
  return DesktopShell.startsHidden(args) || nativeStartedAtLoginEnvironment();
}

/// Starts the desktop shell from `main`. [args] are the launch arguments; a
/// login start or `syncter daemon` passes `--started-at-login` or `--hidden`.
/// False when it failed: the app then opens without the tray.
Future<bool> startDesktopShell(
  ProviderContainer container,
  List<String> args,
) async {
  if (kIsWeb || !isDesktopPlatform()) return true;
  try {
    final shell = container.read(desktopShellProvider);
    await shell.start(
      loaded: await _loadPreferences(container),
      startedAtLogin: launchedHidden(args),
      executablePath: nativeExecutablePath(),
      iconPath: trayIconAsset,
      registerLoginItem: kReleaseMode,
    );
    container.read(localNotificationServiceProvider).onActivated =
        shell.showWindow;
    return true;
  } on Object catch (error) {
    debugPrint('[DesktopShell] start failed: ${error.runtimeType}');
    return false;
  }
}

Future<DesktopPreferences> _loadPreferences(ProviderContainer container) async {
  try {
    return await container.read(desktopPreferencesStoreProvider).read();
  } on Object catch (error) {
    debugPrint('[DesktopShell] switches unreadable: ${error.runtimeType}');
    return const DesktopPreferences();
  }
}

/// Routes the shell's effects to the running app.
@visibleForTesting
class ProviderDesktopHost implements DesktopShellHost {
  ProviderDesktopHost(this._ref);

  final Ref _ref;

  @override
  Future<void> savePreferences(DesktopPreferences preferences) {
    return _ref.read(desktopPreferencesStoreProvider).write(preferences);
  }

  @override
  RunningWork? runningWork() {
    return runningWorkFromScheduler(
          withAppBackups(
            _ref.read(schedulerStateControllerProvider),
            _ref.read(backupQueueControllerProvider),
          ),
        ) ??
        runningWorkFromJobs([
          ..._ref.read(activityJobsProvider),
          ..._ref.read(transferActivityJobsProvider),
        ]);
  }

  @override
  Future<bool> confirmQuit(RunningWork work) async {
    // The lock covers the question. Work goes on at the next start, so the
    // person's Quit counts as the answer.
    if (_ref.exists(appLockControllerProvider) &&
        _ref.read(appLockControllerProvider).locked) {
      return true;
    }
    final context = rootNavigatorKey.currentContext;
    // Without a screen to ask on, keep running rather than drop work.
    if (context == null || !context.mounted) return false;
    return showQuitQuestion(context, work);
  }

  @override
  Future<void> finishWaitingActions() => commitWaitingToasts();

  @override
  Future<void> stopScheduler() async {
    try {
      await _ref.read(schedulerLifecycleProvider).stop(reason: 'quit');
    } on Object catch (error) {
      debugPrint(
        '[DesktopShellHost] scheduler stop skipped: ${error.runtimeType}',
      );
    }
  }

  // SystemNavigator.pop does nothing on Windows: the app would go on without
  // its tray icon and block the next launch.
  @override
  Future<void> exitApp() =>
      ServicesBinding.instance.exitApplication(AppExitType.required);

  @override
  void navigate(TrayActionKind destination) {
    final target = switch (destination) {
      TrayActionKind.openSettings => AppDestination.settings,
      TrayActionKind.openActivity => AppDestination.dashboard,
      _ => AppDestination.backup,
    };
    _ref.read(threeTabIndexProvider).value = threeTabIndexFor(target);
    rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  @override
  Future<bool> showCloseNotice({
    required String title,
    required String body,
  }) async {
    try {
      final notifications = _ref.read(localNotificationServiceProvider);
      if (!await notifications.canPostNotifications()) return false;
      await notifications.showResult(
        notificationId: _closeNoticeNotificationId,
        title: title,
        body: body,
        success: true,
      );
      return true;
    } on Object catch (error) {
      debugPrint(
        '[DesktopShellHost] close notice skipped: ${error.runtimeType}',
      );
      return false;
    }
  }

  BackupQueueController get _queue =>
      _ref.read(backupQueueControllerProvider.notifier);

  /// Backups the person started are the app's own; the scheduler does not know
  /// their ids.
  bool _isAppBackup(String jobId) => _ref
      .read(backupQueueControllerProvider)
      .jobs
      .any((job) => job.id == jobId);

  @override
  Future<void> resumeAll() async {
    for (final job in _ref.read(backupQueueControllerProvider).jobs) {
      if (job.isPaused) _queue.resume(job.id);
    }
    final paused = _ref.read(schedulerStateControllerProvider).paused;
    for (final job in paused) {
      await _schedulerCall(
        () => _ref.read(schedulerTransportProvider).resume(job.jobId),
      );
    }
  }

  @override
  Future<void> pauseJob(String jobId) async {
    if (_isAppBackup(jobId)) return _queue.pause(jobId);
    return _schedulerCall(
      () => _ref.read(schedulerTransportProvider).pause(jobId: jobId),
    );
  }

  @override
  Future<void> cancelJob(String jobId) async {
    if (_isAppBackup(jobId)) return _queue.cancel(jobId);
    return _schedulerCall(
      () => _ref.read(schedulerTransportProvider).cancel(jobId),
    );
  }

  Future<void> _schedulerCall(void Function() call) async {
    try {
      call();
    } on SchedulerException catch (error) {
      debugPrint('[DesktopShellHost] scheduler call failed: ${error.code}');
    }
  }
}
