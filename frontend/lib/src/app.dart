import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'core/notifications/local_notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_settings.dart';
import 'core/widgets/desktop_titlebar.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/dashboard/presentation/dashboard_screen.dart';
import 'features/setup/presentation/setup_screen.dart';
import 'features/dashboard/data/repository_config_service.dart';
import 'features/setup/application/oauth_controller.dart';
import 'features/setup/data/pending_oauth_session_service.dart';
import 'features/settings/data/backup_defaults_service.dart';
import 'features/settings/data/sync_preferences_service.dart';
import 'features/sync/data/mirrored_repository_sync_service.dart';
import 'features/sync/data/synced_settings_sync_service.dart';

// ---------------------------------------------------------------------------
// Desktop-platform detection
// ---------------------------------------------------------------------------

bool _isDesktopPlatform() {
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

bool _usesVirtualWindowFrame() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.windows;
}

bool _usesLinuxResizeFrame() {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.linux;
}

// ---------------------------------------------------------------------------

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final preset = AppThemeCatalog.resolve(appearance.presetId);

    return MaterialApp(
      title: 'Syncter',
      debugShowCheckedModeBanner: false,
      theme: AppThemeBuilder.build(
        preset: preset,
        brightness: Brightness.light,
      ),
      darkTheme: AppThemeBuilder.build(
        preset: preset,
        brightness: Brightness.dark,
      ),
      themeMode: appearance.themeMode,
      builder: (context, child) {
        final content = child ?? const SizedBox.shrink();

        if (!_isDesktopPlatform()) {
          return content;
        }

        // Wrap every page with the custom title bar on desktop.
        Widget framed = _DesktopWindowChrome(child: content);

        if (_usesVirtualWindowFrame()) {
          framed = VirtualWindowFrame(child: framed);
        } else if (_usesLinuxResizeFrame()) {
          framed = DragToResizeArea(child: framed);
        }

        return framed;
      },
      home: const AppRoot(),
    );
  }
}

/// Wraps a child widget with the custom [DesktopTitleBar] above it.
class _DesktopWindowChrome extends StatelessWidget {
  const _DesktopWindowChrome({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const DesktopTitleBar(title: 'Syncter'),
        Expanded(child: child),
      ],
    );
  }
}

class AppRoot extends ConsumerStatefulWidget {
  const AppRoot({super.key});

  @override
  ConsumerState<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends ConsumerState<AppRoot> with WidgetsBindingObserver {
  bool? _hasRepos;
  bool _showSetupForOAuthResume = false;
  Timer? _periodicSyncTimer;
  bool _syncInFlight = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeServices());
  }

  @override
  void dispose() {
    _periodicSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_runSyncOnResumeIfNeeded());
    }
  }

  Future<void> _initializeServices() async {
    ref.read(backupQueueControllerProvider.notifier);
    await ref.read(localNotificationServiceProvider).ensureInitialized();
    _configureSyncListeners();
    await _resumePendingWebOAuthIfNeeded();
    final preferences = await ref
        .read(syncPreferencesServiceProvider)
        .getSettings();
    _configurePeriodicSync(preferences);
    if (!_showSetupForOAuthResume) {
      await _runSyncOnLaunchIfNeeded(preferences);
    }
    await _checkRepos();
  }

  void _configureSyncListeners() {
    ref.listen<AsyncValue<SyncPreferences>>(syncPreferencesControllerProvider, (
      previous,
      next,
    ) {
      final settings = next.asData?.value;
      if (settings == null) {
        return;
      }
      _configurePeriodicSync(settings);
    });
  }

  void _configurePeriodicSync(SyncPreferences preferences) {
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;

    if (!preferences.periodicSyncEnabled || _showSetupForOAuthResume) {
      return;
    }

    _periodicSyncTimer = Timer.periodic(
      Duration(minutes: preferences.periodicIntervalMinutes),
      (_) => unawaited(_runPeriodicSyncIfNeeded()),
    );
  }

  Future<void> _runSyncOnLaunchIfNeeded(SyncPreferences preferences) async {
    try {
      if (!preferences.syncOnLaunch) {
        return;
      }

      await _runMirrorPullSync();
    } catch (error) {
      debugPrint('[AppRoot] launch sync skipped: $error');
    }
  }

  Future<void> _runSyncOnResumeIfNeeded() async {
    if (_showSetupForOAuthResume) {
      return;
    }

    try {
      final preferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      if (!preferences.syncOnResume) {
        return;
      }

      await _runMirrorPullSync();
    } catch (error) {
      debugPrint('[AppRoot] resume sync skipped: $error');
    }
  }

  Future<void> _runPeriodicSyncIfNeeded() async {
    if (_showSetupForOAuthResume) {
      return;
    }

    try {
      final preferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      if (!preferences.periodicSyncEnabled) {
        return;
      }

      await _runMirrorPullSync();
    } catch (error) {
      debugPrint('[AppRoot] periodic sync skipped: $error');
    }
  }

  Future<void> _runMirrorPullSync() async {
    if (_syncInFlight) {
      return;
    }

    _syncInFlight = true;
    try {
      await ref.read(syncedSettingsSyncServiceProvider).syncDocuments();
      await ref.read(mirroredRepositorySyncServiceProvider).syncFromServer();
      ref.invalidate(mirroredRepositoryConflictsProvider);
      ref.invalidate(mirroredRepositoryConflictCountProvider);
      ref.invalidate(syncedSettingsConflictsProvider);
      ref.invalidate(syncedSettingsConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(syncPreferencesControllerProvider);
      ref.invalidate(appearanceSettingsControllerProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      await _checkRepos();
    } finally {
      _syncInFlight = false;
    }
  }

  Future<void> _resumePendingWebOAuthIfNeeded() async {
    if (!kIsWeb) {
      return;
    }

    final query = Uri.base.queryParameters;
    if (!query.containsKey('code') && !query.containsKey('error')) {
      return;
    }

    final pending = await ref.read(pendingOAuthSessionServiceProvider).load();
    if (pending == null) {
      return;
    }

    if (mounted) {
      setState(() {
        _showSetupForOAuthResume = true;
      });
    }

    await ref
        .read(oAuthControllerProvider.notifier)
        .resumeFromWebCallback(Uri.base);
  }

  Future<void> _checkRepos() async {
    final hasRepos = await ref
        .read(repositoryConfigServiceProvider)
        .hasRepositories();
    if (mounted) {
      setState(() {
        _hasRepos = hasRepos;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasRepos == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_showSetupForOAuthResume) {
      return const SetupScreen();
    }

    if (_hasRepos == false) {
      return const SetupScreen();
    }

    return const DashboardScreen();
  }
}
