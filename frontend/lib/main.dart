import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'src/app.dart';
import 'src/core/ffi/bridge_platform.dart';
import 'src/core/desktop/desktop_shell_provider.dart';
import 'src/core/ffi/scheduler_lifecycle.dart';
import 'src/core/notifications/local_notification_service.dart';
import 'src/core/notifications/root_navigator_key.dart';
import 'src/core/observers/riverpod_observer.dart';
import 'src/core/vault/vault_providers.dart';
import 'src/features/folder_sync/application/folder_sync_stop_watcher.dart';
import 'src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import 'src/features/sync/application/background_worker.dart';

/// Whether the app is running on a native desktop platform.
///
/// Used to decide whether to initialise [WindowManager] and hide the
/// native title bar.
bool get _isDesktopPlatform {
  if (kIsWeb) return false;
  switch (defaultTargetPlatform) {
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      return true;
    default:
      return false;
  }
}

Future<void> main([List<String> args = const <String>[]]) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!claimDesktopInstance(args)) return;

  if (_isDesktopPlatform) {
    final window = WindowManager.instance.getCurrent()!;
    final systemBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;

    window.titleBarStyle = TitleBarStyle.hidden;
    window.isWindowControlButtonsVisible = false;
    window.setSize(const Size(1280, 720).toNative(), false);
    window.center();
    // Low enough to exercise the compact/tab-bar layout while still
    // leaving the settings and backup forms usable.
    window.minimumSize = const Size(640, 480).toNative();
    // Paint the launch canvas, not white, before Flutter's first frame.
    window.backgroundColor =
        (systemBrightness == Brightness.dark
                ? const Color(0xFF000000)
                : const Color(0xFFFFFFFF))
            .toNative();
    window.isVisibleInTaskbar = true;
    window.title = 'Syncter — Encrypted Backup';
    // A login start or `syncter daemon` start stays in the tray; the shell
    // hides it too.
    if (!launchedHidden(args)) {
      window.show();
      window.focus();
    }
  }

  await FFIBridge.configure();

  final container = ProviderContainer(
    // Logs every provider change: debug builds only.
    observers: [if (kDebugMode) SyncterRiverpodObserver()],
  );
  await container.read(schedulerLifecycleProvider).initialize();
  await initializeBackgroundWork();
  // Tray, login item and close behaviour. Native platforms only.
  if (!await startDesktopShell(container, args)) {
    // Without the tray nothing else could bring a hidden window up.
    WindowManager.instance.getCurrent()?.show();
  }
  // Opens the local vault, or routes to first setup or the locked screen.
  await container.read(vaultGateControllerProvider.notifier).start();

  // A notification tapped while the app was not running is reported to the
  // plugin at startup, before the stop watcher registers its handler.
  // The service holds the payload until one exists.
  try {
    await container.read(localNotificationServiceProvider).ensureInitialized();
  } on Object catch (error) {
    debugPrint('[main] notification init failed: $error');
  }

  // A tapped "Sync stopped" notification opens the pair page it names.
  // The route lives here, at app level, so the stop watcher (application
  // layer) never imports the pair page; the watcher hands over the pair and
  // its repository. The handler can fire before the first frame is out, so
  // the push waits for the navigator.
  openFolderSyncPairPage = (pair, repository) {
    void push() {
      rootNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              FolderSyncPairDetailScreen(pair: pair, repository: repository),
        ),
      );
    }

    void pushWhenReady(int framesLeft) {
      if (rootNavigatorKey.currentState != null) {
        push();
        return;
      }
      if (framesLeft <= 0) return;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => pushWhenReady(framesLeft - 1),
      );
    }

    pushWhenReady(60);
  };

  runApp(UncontrolledProviderScope(container: container, child: const MyApp()));
}
