import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/activity/application/activity_jobs.dart';
import '../../features/dashboard/application/repository_browser_controller.dart';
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
    host: _ProviderDesktopHost(ref),
    platform: _platformOf(defaultTargetPlatform),
  );
  ref.onDispose(shell.dispose);

  // The tray follows the scheduler and the backup list. Both listeners live
  // as long as the shell.
  ref.listen(schedulerStateControllerProvider, (_, next) {
    shell.onSchedulerState(next);
  });
  ref.listen(repositoriesProvider, (_, next) {
    final repositories = next.asData?.value;
    if (repositories != null) shell.setHasBackups(repositories.isNotEmpty);
  }, fireImmediately: true);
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
  if (nativeClaimSingleInstance(_desktopInstanceId, args)) return true;
  nativeExitProcess();
  return false;
}

/// Whether this launch is a login start or a `syncter daemon` start, which
/// opens hidden in the tray.
bool launchedHidden(List<String> args) {
  return args.contains(DesktopShell.startedAtLoginArgument) ||
      args.contains('--hidden') ||
      nativeStartedAtLoginEnvironment();
}

/// Starts the desktop shell from `main`. [args] are the launch arguments; a
/// login start or `syncter daemon` passes `--started-at-login` or `--hidden`.
Future<void> startDesktopShell(
  ProviderContainer container,
  List<String> args,
) async {
  if (kIsWeb || !isDesktopPlatform()) return;
  final shell = container.read(desktopShellProvider);
  final loaded = await container.read(desktopPreferencesStoreProvider).read();
  await shell.start(
    loaded: loaded,
    startedAtLogin: launchedHidden(args),
    executablePath: nativeExecutablePath(),
    iconPath: trayIconAsset,
  );
}

/// Routes the shell's effects to the running app.
class _ProviderDesktopHost implements DesktopShellHost {
  _ProviderDesktopHost(this._ref);

  final Ref _ref;

  @override
  Future<void> savePreferences(DesktopPreferences preferences) {
    return _ref.read(desktopPreferencesStoreProvider).write(preferences);
  }

  @override
  RunningWork? runningWork() {
    final fromScheduler = runningWorkFromScheduler(
      _ref.read(schedulerStateControllerProvider),
    );
    if (fromScheduler != null) return fromScheduler;
    // Manual backups, restores, downloads and other activity jobs.
    final running = _ref
        .read(activityJobsProvider)
        .where((job) => job.running)
        .toList();
    if (running.isEmpty) return null;
    return RunningWork(
      headline: 'A job is running',
      body: '${running.first.title}. If you quit, it stops now.',
    );
  }

  @override
  Future<bool> confirmQuit(RunningWork work) async {
    final context = rootNavigatorKey.currentContext;
    // Without a screen to ask on, keep running rather than drop work.
    if (context == null || !context.mounted) return false;
    return showQuitQuestion(context, work);
  }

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

  @override
  Future<void> exitApp() => SystemNavigator.pop();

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
  Future<void> showCloseNotice({
    required String title,
    required String body,
  }) async {
    try {
      await _ref
          .read(localNotificationServiceProvider)
          .showResult(
            notificationId: _closeNoticeNotificationId,
            title: title,
            body: body,
            success: true,
          );
    } on Object catch (error) {
      debugPrint(
        '[DesktopShellHost] close notice skipped: ${error.runtimeType}',
      );
    }
  }

  @override
  Future<void> pauseAll() => _schedulerCall(
    () => _ref.read(schedulerTransportProvider).pause(all: true),
  );

  @override
  Future<void> resumeAll() async {
    final paused = _ref.read(schedulerStateControllerProvider).paused;
    for (final job in paused) {
      await _schedulerCall(
        () => _ref.read(schedulerTransportProvider).resume(job.jobId),
      );
    }
  }

  @override
  Future<void> pauseJob(String jobId) => _schedulerCall(
    () => _ref.read(schedulerTransportProvider).pause(jobId: jobId),
  );

  @override
  Future<void> cancelJob(String jobId) =>
      _schedulerCall(() => _ref.read(schedulerTransportProvider).cancel(jobId));

  Future<void> _schedulerCall(void Function() call) async {
    try {
      call();
    } on SchedulerException catch (error) {
      debugPrint('[DesktopShellHost] scheduler call failed: ${error.code}');
    }
  }
}
