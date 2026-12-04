import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'src/app.dart';
import 'src/core/ffi/bridge_platform.dart';
import 'src/core/observers/riverpod_observer.dart';
import 'src/core/vault/vault_providers.dart';
import 'src/core/vault/background_vault_store.dart';
import 'src/core/vault/vault_service.dart';
import 'src/core/vault/vault_store_platform.dart';
import 'src/features/folder_sync/application/folder_sync_background.dart';

/// Whether the app is running on a native desktop platform.
///
/// Used to decide whether to initialise [windowManager] and hide the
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (_isDesktopPlatform) {
    await windowManager.ensureInitialized();

    final windowOptions = WindowOptions(
      size: const Size(1280, 720),
      // Low enough to exercise the compact/tab-bar layout while still
      // leaving the settings and backup forms usable.
      minimumSize: const Size(640, 480),
      center: true,
      skipTaskbar: false,
      title: 'Syncter — Encrypted Backup',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );

    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  await FFIBridge.configure();
  await initializeFolderSyncBackground();

  final store = await openVaultStore();
  final vault = VaultService(
    store: store,
    backgroundStore: BackgroundVaultStore(),
  );
  await vault.init();

  runApp(
    ProviderScope(
      // Logs every provider change: debug builds only.
      observers: [if (kDebugMode) SyncterRiverpodObserver()],
      overrides: [vaultServiceProvider.overrideWithValue(vault)],
      child: const MyApp(),
    ),
  );
}
