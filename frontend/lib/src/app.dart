import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'core/notifications/local_notification_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_settings.dart';
import 'core/widgets/command_palette.dart';
import 'core/widgets/desktop_title_bar.dart';
import 'core/platform_detection.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/connections/application/connect_controller.dart';
import 'features/connections/presentation/connect_screen.dart';
import 'features/dashboard/data/repository_config_service.dart';
import 'features/dashboard/presentation/dashboard_screen.dart';
import 'features/settings/data/backup_defaults_service.dart';
import 'features/settings/data/sync_preferences_service.dart';
import 'features/settings/presentation/settings_screen.dart';
import 'features/setup/data/pending_oauth_session_service.dart';
import 'features/sync/data/mirrored_repository_sync_service.dart';
import 'features/sync/data/synced_settings_sync_service.dart';

// ---------------------------------------------------------------------------

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final preset = AppThemeCatalog.resolve(appearance.presetId);

    // Syncter Mono ships two palettes — the dark noir (#000 canvas +
    // white accent) and the light noir inversion (#FFF canvas + black accent).
    // ThemeMode lets the user pick; we build both and let Material select.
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

        if (!isDesktopPlatform()) {
          return content;
        }

        // Wrap every page with the custom title bar on desktop.
        Widget framed = _DesktopWindowChrome(child: content);

        if (usesVirtualWindowFrame()) {
          framed = VirtualWindowFrame(child: framed);
        } else if (usesLinuxResizeFrame()) {
          framed = DragToResizeArea(child: framed);
        }

        // The builder sits above the Navigator, which owns the app's Overlay.
        // Widgets built here (like the [DesktopTitleBar]) therefore have no
        // Overlay ancestor, and its [Tooltip]s would throw
        // "No Overlay widget found". Host the framed tree inside a dedicated
        // full-screen [Overlay] so those tooltips have one to render into —
        // layout is unchanged because the entry fills the window.
        return _OverlayHost(child: framed);
      },
      home: const _KeyboardShell(child: AppRoot()),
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
        const DesktopTitleBar(),
        Expanded(child: child),
      ],
    );
  }
}

/// Hosts [child] inside a full-screen [Overlay].
///
/// [Tooltip] (and other Overlay-dependent widgets) require an [Overlay]
/// ancestor. The [MaterialApp.builder] context is above the Navigator — which
/// owns the app's real Overlay — so anything framed there would have none.
/// This widget supplies one, sized to the window, without affecting layout:
/// the sole entry fills the available space.
class _OverlayHost extends StatefulWidget {
  const _OverlayHost({required this.child});

  final Widget child;

  @override
  State<_OverlayHost> createState() => _OverlayHostState();
}

class _OverlayHostState extends State<_OverlayHost> {
  // The entry is created once; [OverlayState] only reads `initialEntries` in
  // `initState`, so recreating it per build would leave the tree stale.
  late final OverlayEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = OverlayEntry(builder: (_) => widget.child);
  }

  @override
  void didUpdateWidget(_OverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Re-run the entry's builder so theme/navigator changes reach the framed
    // tree instead of freezing it at the first build.
    _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(initialEntries: [_entry]);
  }
}

/// Wraps the entire app with a keyboard shortcut shell that intercepts
/// Cmd/Ctrl+P for the command palette and other system-level shortcuts.
class _KeyboardShell extends StatefulWidget {
  const _KeyboardShell({required this.child});

  final Widget child;

  @override
  State<_KeyboardShell> createState() => _KeyboardShellState();
}

class _KeyboardShellState extends State<_KeyboardShell> {
  void _openCommandPalette() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      final topRoute = ModalRoute.of(context);
      if (topRoute?.settings.name == 'commandPalette') return;
    }

    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        settings: const RouteSettings(name: 'commandPalette'),
        pageBuilder: (_, _, _) => _buildPalette(context),
        transitionsBuilder: (_, animation, _, child) {
          if (reduceMotion) return child;
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 120),
      ),
    );
  }

  Widget _buildPalette(BuildContext context) {
    return CommandPalette(
      commands: [
        PaletteCommand(
          id: 'new-backup',
          label: 'New Backup',
          category: 'Backup',
          icon: Icons.backup_rounded,
          keywords: ['backup', 'snapshot', 'create'],
          shortcut: 'Ctrl+N',
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const ConnectScreen())),
        ),
        PaletteCommand(
          id: 'add-repository',
          label: 'Add Repository',
          category: 'Repository',
          icon: Icons.add_circle_outline_rounded,
          keywords: ['add', 'new', 'create', 'repo'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const ConnectScreen())),
        ),
        PaletteCommand(
          id: 'refresh-dashboard',
          label: 'Refresh Repositories',
          category: 'Repository',
          icon: Icons.refresh_rounded,
          keywords: ['refresh', 'reload', 'sync'],
          shortcut: 'Ctrl+R',
          onInvoke: () {
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
        PaletteCommand(
          id: 'open-settings',
          label: 'Open Settings',
          category: 'Navigate',
          icon: Icons.settings_rounded,
          keywords: ['settings', 'preferences', 'config'],
          shortcut: 'Ctrl+,',
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'go-dashboard',
          label: 'Go to Dashboard',
          category: 'Navigate',
          icon: Icons.dashboard_rounded,
          keywords: ['home', 'dashboard', 'repos'],
          onInvoke: () {
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
        PaletteCommand(
          id: 'sync-now',
          label: 'Sync Now',
          category: 'Sync',
          icon: Icons.sync_rounded,
          keywords: ['sync', 'push', 'pull', 'mirror'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'logout',
          label: 'Log Out',
          category: 'Account',
          icon: Icons.logout_rounded,
          keywords: ['logout', 'sign out', 'disconnect'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'dark-mode',
          label: 'Switch to Dark Mode',
          category: 'Appearance',
          icon: Icons.dark_mode_rounded,
          keywords: ['dark', 'theme', 'mode', 'appearance'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'light-mode',
          label: 'Switch to Light Mode',
          category: 'Appearance',
          icon: Icons.light_mode_rounded,
          keywords: ['light', 'theme', 'mode', 'appearance'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'restore',
          label: 'Restore Snapshot',
          category: 'Backup',
          icon: Icons.restore_rounded,
          keywords: ['restore', 'recover', 'extract'],
          onInvoke: () {
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
        PaletteCommand(
          id: 'browse-snapshots',
          label: 'Browse Snapshots',
          category: 'Backup',
          icon: Icons.folder_open_rounded,
          keywords: ['browse', 'snapshot', 'files', 'explore'],
          onInvoke: () {
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
        PaletteCommand(
          id: 'queue-panel',
          label: 'View Backup Queue',
          category: 'Backup',
          icon: Icons.queue_rounded,
          keywords: ['queue', 'jobs', 'running', 'pending'],
          onInvoke: () {
            Navigator.of(context).popUntil((route) => route.isFirst);
          },
        ),
        PaletteCommand(
          id: 'conflicts',
          label: 'Review Sync Conflicts',
          category: 'Sync',
          icon: Icons.rule_folder_rounded,
          keywords: ['conflict', 'merge', 'review', 'sync'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        PaletteCommand(
          id: 'prune',
          label: 'Prune Repository',
          category: 'Repository',
          icon: Icons.cleaning_services_rounded,
          keywords: ['prune', 'clean', 'forget', 'remove'],
          onInvoke: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) return widget.child;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyP, control: true):
            _openCommandPalette,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const ConnectScreen()));
        },
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
          Navigator.of(context).popUntil((route) => route.isFirst);
        },
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
        },
      },
      child: Focus(autofocus: true, canRequestFocus: true, child: widget.child),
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
  ProviderSubscription<AsyncValue<SyncPreferences>>?
  _syncPreferencesSubscription;
  bool _syncInFlight = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configureSyncListeners();
    unawaited(_initializeServices());
  }

  @override
  void dispose() {
    _periodicSyncTimer?.cancel();
    _syncPreferencesSubscription?.close();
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
    await _resumePendingWebOAuthIfNeeded();
    await _checkRepos();
    unawaited(_initializeBackgroundServices());
  }

  Future<void> _initializeBackgroundServices() async {
    try {
      await ref.read(localNotificationServiceProvider).ensureInitialized();
      final preferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      _configurePeriodicSync(preferences);
      if (!_showSetupForOAuthResume) {
        await _runSyncOnLaunchIfNeeded(preferences);
      }
    } catch (error) {
      debugPrint('[AppRoot] background initialization skipped: $error');
    }
  }

  void _configureSyncListeners() {
    _syncPreferencesSubscription?.close();
    _syncPreferencesSubscription = ref
        .listenManual<AsyncValue<SyncPreferences>>(
          syncPreferencesControllerProvider,
          (previous, next) {
            final settings = next.asData?.value;
            if (settings == null) {
              return;
            }
            _configurePeriodicSync(settings);
          },
        );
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
        .read(connectControllerProvider.notifier)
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
      return const ConnectScreen();
    }

    if (_hasRepos == false) {
      return const ConnectScreen();
    }

    return const DashboardScreen();
  }
}
