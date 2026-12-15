import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'core/database/external_change_monitor.dart';
import 'core/notifications/local_notification_service.dart';
import 'core/platform/browser_url.dart';
import 'core/platform/folder_access.dart';
import 'core/platform_detection.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_settings.dart';
import 'core/utils/user_facing_errors.dart';
import 'core/vault/vault_providers.dart';
import 'core/widgets/app_destination.dart';
import 'core/widgets/command_palette.dart';
import 'core/widgets/desktop_title_bar.dart';
import 'core/widgets/three_tab_shell.dart';
import 'core/widgets/tone/tone_button.dart';
import 'core/widgets/tone/tone_illustration.dart';
import 'core/widgets/tone/tone_progress.dart';
import 'core/widgets/tone/tone_toast.dart';
import 'core/widgets/tone/tone_tokens.dart';
import 'features/account/presentation/vault_gate.dart';
import 'features/auth/application/auth_controller.dart';
import 'features/auth/domain/user.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/backup/presentation/backup_plan_screen.dart';
import 'features/backup/presentation/backup_screen.dart';
import 'features/connections/application/connect_controller.dart';
import 'features/connections/presentation/connect_screen.dart';
import 'features/dashboard/application/repository_browser_controller.dart';
import 'features/dashboard/data/repository_config_service.dart';
import 'features/dashboard/data/repository_metadata_cache_service.dart';
import 'features/dashboard/domain/repository_config.dart';
import 'features/dashboard/presentation/activity_screen.dart';
import 'features/folder_sync/application/folder_sync_scheduler.dart';
import 'features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'features/recovery/data/recovery_providers.dart';
import 'features/restore/presentation/restore_screen.dart';
import 'features/settings/application/pending_sign_out_provider.dart';
import 'features/settings/data/backup_defaults_service.dart';
import 'features/settings/data/sync_preferences_service.dart';
import 'features/settings/presentation/repository_settings_screen.dart';
import 'features/setup/data/pending_oauth_session_service.dart';
import 'features/sharing/data/sharing_service.dart';
import 'features/sync/application/sync_job_queue.dart';
import 'features/sync/data/mirrored_repository_sync_service.dart';
import 'features/sync/data/synced_settings_sync_service.dart';
import 'features/sync/presentation/sync_conflicts_screen.dart';
import 'features/welcome/presentation/welcome_screen.dart';

// ---------------------------------------------------------------------------

/// Root navigator key so the command palette and shortcuts keep working on
/// routes pushed after Home.
final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();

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
      navigatorKey: _rootNavigatorKey,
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

        // Host the shortcut layer above the Navigator so shortcuts and the
        // command palette work on every route, not just Home.
        final app = _CommandPaletteHost(
          navigatorKey: _rootNavigatorKey,
          child: content,
        );

        if (!isDesktopPlatform()) {
          // Phones: tapping outside a field puts the keyboard away, so it
          // never hides the button the user is reaching for.
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: app,
          );
        }

        // Wrap every page with the custom title bar on desktop.
        Widget framed = _DesktopWindowChrome(child: app);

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

/// Wraps the whole app with the global shortcut layer and hosts the command
/// palette above the Navigator, so both keep working on every pushed route.
class _CommandPaletteHost extends ConsumerStatefulWidget {
  const _CommandPaletteHost({required this.navigatorKey, required this.child});

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<_CommandPaletteHost> createState() =>
      _CommandPaletteHostState();
}

class _CommandPaletteHostState extends ConsumerState<_CommandPaletteHost> {
  bool _paletteOpen = false;
  bool _syncInFlight = false;

  NavigatorState? get _navigator => widget.navigatorKey.currentState;

  BuildContext? get _navigatorContext => _navigator?.overlay?.context;

  void _openCommandPalette() {
    final navigator = _navigator;
    if (navigator == null || _paletteOpen) return;

    _paletteOpen = true;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    final route = PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      settings: const RouteSettings(name: 'commandPalette'),
      pageBuilder: (_, _, _) => CommandPalette(commands: _buildCommands()),
      transitionsBuilder: (_, animation, _, child) {
        if (reduceMotion) return child;
        return FadeTransition(opacity: animation, child: child);
      },
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 120),
    );

    unawaited(
      navigator.push(route).whenComplete(() {
        _paletteOpen = false;
      }),
    );
  }

  List<PaletteCommand> _buildCommands() {
    final signedIn = ref.read(authControllerProvider).value != null;

    return [
      PaletteCommand(
        id: 'new-backup',
        label: 'Back up now',
        category: 'Backups',
        glyph: 'hard-drive-upload',
        keywords: ['backup', 'snapshot', 'create'],
        shortcut: 'Ctrl+N',
        onInvoke: () =>
            _afterPaletteDismiss(() => _openDestination(AppDestination.backup)),
      ),
      PaletteCommand(
        id: 'add-repository',
        label: 'New backup',
        category: 'Backups',
        glyph: 'circle-plus',
        keywords: ['add', 'new', 'create', 'backup'],
        onInvoke: () =>
            _afterPaletteDismiss(() => _pushInBackup(const ConnectScreen())),
      ),
      PaletteCommand(
        id: 'refresh-dashboard',
        label: 'Refresh backups',
        category: 'Backups',
        glyph: 'refresh-cw',
        keywords: ['refresh', 'reload', 'sync'],
        shortcut: 'Ctrl+R',
        onInvoke: _refreshRepositories,
      ),
      PaletteCommand(
        id: 'restore',
        label: 'Recover files',
        category: 'Backups',
        glyph: 'rotate-ccw',
        keywords: ['restore', 'recover', 'extract'],
        onInvoke: () => _afterPaletteDismiss(
          () => _openDestination(AppDestination.restore),
        ),
      ),
      PaletteCommand(
        id: 'browse-snapshots',
        label: 'Browse files',
        category: 'Backups',
        glyph: 'folder-open',
        keywords: ['browse', 'version', 'files', 'explore'],
        onInvoke: () =>
            _afterPaletteDismiss(() => _openDestination(AppDestination.browse)),
      ),
      PaletteCommand(
        id: 'queue-panel',
        label: 'View backup activity',
        category: 'Backups',
        glyph: 'list-ordered',
        keywords: ['queue', 'jobs', 'running', 'pending'],
        onInvoke: () => _afterPaletteDismiss(_openActivity),
      ),
      PaletteCommand(
        id: 'prune',
        label: 'Clean up old versions',
        category: 'Backups',
        glyph: 'brush-cleaning',
        keywords: ['cleanup', 'clean', 'old versions', 'remove'],
        onInvoke: () => _afterPaletteDismiss(_openRepositorySettings),
      ),
      PaletteCommand(
        id: 'open-settings',
        label: 'Open settings',
        category: 'Navigate',
        glyph: 'settings',
        keywords: ['settings', 'preferences', 'config'],
        shortcut: 'Ctrl+,',
        onInvoke: () => _afterPaletteDismiss(
          () => _openDestination(AppDestination.settings),
        ),
      ),
      PaletteCommand(
        id: 'go-dashboard',
        label: 'Go to Backups',
        category: 'Navigate',
        glyph: 'layout-dashboard',
        keywords: ['home', 'backups', 'dashboard'],
        onInvoke: () => _afterPaletteDismiss(
          () => _openDestination(AppDestination.dashboard),
        ),
      ),
      PaletteCommand(
        id: 'sync-now',
        label: 'Sync now',
        category: 'Sync',
        glyph: 'refresh-ccw',
        keywords: ['sync', 'push', 'pull', 'mirror'],
        onInvoke: () => unawaited(_syncNow()),
      ),
      PaletteCommand(
        id: 'conflicts',
        label: 'Review sync conflicts',
        category: 'Sync',
        glyph: 'folder-cog',
        keywords: ['conflict', 'merge', 'review', 'sync'],
        onInvoke: () => _afterPaletteDismiss(
          () => _pushInBackup(const SyncConflictsScreen()),
        ),
      ),
      if (signedIn)
        PaletteCommand(
          id: 'logout',
          label: 'Sign out',
          category: 'Account',
          glyph: 'log-out',
          keywords: ['logout', 'sign out', 'disconnect'],
          onInvoke: _logOut,
        ),
      PaletteCommand(
        id: 'dark-mode',
        label: 'Switch to dark mode',
        category: 'Appearance',
        glyph: 'moon',
        keywords: ['dark', 'theme', 'mode', 'appearance'],
        onInvoke: () => unawaited(_setThemeMode(ThemeMode.dark)),
      ),
      PaletteCommand(
        id: 'light-mode',
        label: 'Switch to light mode',
        category: 'Appearance',
        glyph: 'sun',
        keywords: ['light', 'theme', 'mode', 'appearance'],
        onInvoke: () => unawaited(_setThemeMode(ThemeMode.light)),
      ),
    ];
  }

  /// Runs [action] once the palette route has left the navigator, so a
  /// replacement targets the underlying destination rather than the overlay.
  void _afterPaletteDismiss(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      action();
    });
  }

  void _openDestination(AppDestination destination) {
    final context = _navigatorContext;
    if (context == null) return;
    final tab = threeTabIndexFor(destination);
    ref.read(threeTabIndexProvider).value = tab;
    Navigator.of(context).popUntil((route) => route.isFirst);
    // Landing on a tab always starts from that tab's root.
    tabNavigatorKeys[tab].currentState?.popUntil((route) => route.isFirst);
    if (destination == AppDestination.backup ||
        destination == AppDestination.restore) {
      _pushBackupDestination(destination);
    }
  }

  /// Palette jumps start from the Backup root so the stack never piles up.
  void _popBackupToRoot() {
    backupNavigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  void _pushBackupDestination(AppDestination destination) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final repository = ref.read(selectedRepositoryProvider).value;
      if (repository == null) return;
      _popBackupToRoot();
      backupNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => destination == AppDestination.backup
              ? BackupScreen(repository: repository)
              : RestoreScreen(repository: repository),
        ),
      );
    });
  }

  void _openActivity() {
    final context = _navigatorContext;
    if (context == null) return;
    ref.read(threeTabIndexProvider).value = 1;
    Navigator.of(context).popUntil((route) => route.isFirst);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final repository = ref.read(selectedRepositoryProvider).value;
      if (repository == null) return;
      _popBackupToRoot();
      backupNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ActivityScreen(repository: repository),
        ),
      );
    });
  }

  void _pushInBackup(Widget screen) {
    final context = _navigatorContext;
    if (context == null) return;
    ref.read(threeTabIndexProvider).value = 1;
    Navigator.of(context).popUntil((route) => route.isFirst);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popBackupToRoot();
      backupNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => screen),
      );
    });
  }

  void _openRepositorySettings() {
    final context = _navigatorContext;
    if (context == null) return;
    final repository = ref.read(selectedRepositoryProvider).value;
    if (repository == null) {
      _showMessage('Create a backup first.', type: ToneToastType.warning);
      return;
    }
    ref.read(threeTabIndexProvider).value = 1;
    Navigator.of(context).popUntil((route) => route.isFirst);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popBackupToRoot();
      backupNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => RepositorySettingsScreen(repository: repository),
        ),
      );
    });
  }

  void _refreshRepositories() {
    ref.invalidate(repositoriesProvider);
    _showMessage('Refreshing backups…');
  }

  Future<void> _syncNow() async {
    if (_syncInFlight) {
      _showMessage('Sync is already running.');
      return;
    }

    _syncInFlight = true;
    _showMessage('Syncing…');
    try {
      final settingsResult = await ref
          .read(syncedSettingsSyncServiceProvider)
          .syncDocuments();
      final repositoriesResult = await ref
          .read(mirroredRepositorySyncServiceProvider)
          .syncFromServer();
      await ref.read(folderSyncMetadataSyncServiceProvider).sync();
      try {
        await ref.read(sharingServiceProvider).publishIdentity();
      } catch (_) {
        // Sharing is optional until the server is upgraded.
      }

      ref.invalidate(mirroredRepositoryConflictsProvider);
      ref.invalidate(mirroredRepositoryConflictCountProvider);
      ref.invalidate(syncedSettingsConflictsProvider);
      ref.invalidate(syncedSettingsConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(repositoriesProvider);

      if (settingsResult.skipped && repositoriesResult.skipped) {
        _showMessage(
          'Log in to the sync backend before syncing.',
          type: ToneToastType.warning,
        );
        return;
      }

      final conflictCount =
          settingsResult.conflictCount + repositoriesResult.conflictCount;
      if (conflictCount == 0) {
        _showMessage('Sync complete.', type: ToneToastType.success);
      } else {
        // HO-4: the conflicts variant of "Sync complete" is info.
        _showMessage(
          'Sync complete: $conflictCount conflict'
          '${conflictCount == 1 ? '' : 's'} ready for review.',
          type: ToneToastType.info,
        );
      }
    } catch (error) {
      debugPrint('[CommandPalette] sync failed: $error');
      if (!mounted) return;
      final context = _navigatorContext;
      if (context != null && context.mounted) {
        showSyncFailedToast(context, onRetry: () => unawaited(_syncNow()));
      }
    } finally {
      _syncInFlight = false;
    }
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    try {
      await ref
          .read(appearanceSettingsControllerProvider.notifier)
          .updateThemeMode(mode);
    } catch (error) {
      debugPrint('[CommandPalette] theme update failed: $error');
      _showMessage(
        'Could not change the appearance. Try again.',
        type: ToneToastType.error,
      );
    }
  }

  /// D-02 / HO-4 #9: sign out is an A3 undo action. The session stays signed
  /// in until the undo toast expires; Undo keeps it.
  void _logOut() {
    final context = _navigatorContext;
    if (context == null) return;
    startPendingSignOut(
      context,
      logPrefix: 'CommandPalette',
      onError: (_) {
        _showMessage(
          'Could not sign out. Try again.',
          type: ToneToastType.error,
        );
      },
    );
  }

  void _showMessage(
    String message, {
    ToneToastType type = ToneToastType.info,
    String? sub,
  }) {
    if (!mounted) return;
    final context = _navigatorContext;
    if (context == null) return;
    showToneToast(context, message: message, sub: sub, type: type);
  }

  /// Shortcuts stay dormant while the palette owns the keyboard.
  void _runShortcut(VoidCallback action) {
    if (_paletteOpen) return;
    action();
  }

  @override
  Widget build(BuildContext context) {
    // Match the platform convention: Command on macOS, Control elsewhere
    // (including the web build, where Theme mirrors the host OS).
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;

    // Do not let app-wide shortcuts bypass the vault gate. The palette opens
    // repository and onboarding routes, so it stays dormant while locked.
    final shortcutsEnabled = !vaultGateBlocksApp(ref);

    return CallbackShortcuts(
      bindings: shortcutsEnabled
          ? <ShortcutActivator, VoidCallback>{
              SingleActivator(
                LogicalKeyboardKey.keyP,
                meta: isMac,
                control: !isMac,
              ): _openCommandPalette,
              SingleActivator(
                LogicalKeyboardKey.keyN,
                meta: isMac,
                control: !isMac,
              ): () =>
                  _runShortcut(() => _openDestination(AppDestination.backup)),
              SingleActivator(
                LogicalKeyboardKey.keyR,
                meta: isMac,
                control: !isMac,
              ): () =>
                  _runShortcut(_refreshRepositories),
              SingleActivator(
                LogicalKeyboardKey.comma,
                meta: isMac,
                control: !isMac,
              ): () =>
                  _runShortcut(() => _openDestination(AppDestination.settings)),
            }
          : const <ShortcutActivator, VoidCallback>{},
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
  static const _startupTimeout = Duration(seconds: 20);

  bool? _hasRepos;
  // First-run setup: once the first location exists, steps 2 and 3 (what to
  // back up, how often) follow before the main tabs.
  bool _sawNoRepos = false;
  bool _offerBackupPlan = false;
  bool _starting = true;
  bool _startupInFlight = false;
  Object? _startupError;
  Timer? _startupTimeoutTimer;
  Completer<void>? _startupTimeoutCompleter;
  bool _showSetupForOAuthResume = false;
  Timer? _periodicSyncTimer;
  ProviderSubscription<AsyncValue<SyncPreferences>>?
  _syncPreferencesSubscription;
  ProviderSubscription<VaultGateState>? _vaultGateSubscription;
  ProviderSubscription<AsyncValue<User?>>? _authSubscription;
  ProviderSubscription<AsyncValue<List<RepositoryConfig>>>?
  _repositoriesSubscription;
  bool _servicesStarted = false;
  DateTime? _pausedAt;
  bool _syncInFlight = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configureSyncListeners();
    _repositoriesSubscription = ref.listenManual(repositoriesProvider, (
      previous,
      next,
    ) {
      final repositories = next.asData?.value;
      if (repositories == null) return;
      final hasRepos = repositories.isNotEmpty;
      if (_hasRepos != hasRepos && mounted) {
        setState(() => _setHasRepos(hasRepos));
      }
    });
    _authSubscription = ref.listenManual(authControllerProvider, (
      previous,
      next,
    ) {
      if (next.hasValue && next.value != null) {
        unawaited(_syncVaultToServer());
      }
    });
    if (!vaultGateBlocksApp(ref)) {
      _startServicesOnce();
    } else {
      _vaultGateSubscription = ref.listenManual(vaultGateControllerProvider, (
        previous,
        next,
      ) {
        if (!vaultGateBlocksApp(ref)) _startServicesOnce();
      });
    }
  }

  void _startServicesOnce() {
    if (_servicesStarted) return;
    _servicesStarted = true;
    unawaited(_initializeServices());
  }

  @override
  void dispose() {
    _periodicSyncTimer?.cancel();
    _startupTimeoutTimer?.cancel();
    final startupTimeout = _startupTimeoutCompleter;
    if (startupTimeout != null && !startupTimeout.isCompleted) {
      startupTimeout.completeError(
        StateError('AppRoot was disposed before startup finished.'),
      );
    }
    _startupTimeoutCompleter = null;
    _syncPreferencesSubscription?.close();
    _vaultGateSubscription?.close();
    _authSubscription?.close();
    _repositoriesSubscription?.close();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
      ref.read(folderSyncSchedulerProvider).stop();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final pausedAt = _pausedAt;
      _pausedAt = null;
      if (pausedAt != null &&
          DateTime.now().difference(pausedAt) >= const Duration(minutes: 5) &&
          ref.read(vaultGateControllerProvider) == VaultGateState.unlocked) {
        ref.read(vaultGateControllerProvider.notifier).lock();
        return;
      }
      ref.read(folderSyncSchedulerProvider).start();
      ref.read(syncJobQueueProvider).startPeriodicEvaluation();
      unawaited(ref.read(folderSyncSchedulerProvider).runDue());
      unawaited(_runSyncOnResumeIfNeeded());
    }
  }

  Future<void> _initializeServices() async {
    if (_startupInFlight) return;
    _startupInFlight = true;

    final timeoutCompleter = Completer<void>();
    _startupTimeoutCompleter = timeoutCompleter;
    _startupTimeoutTimer?.cancel();
    _startupTimeoutTimer = Timer(_startupTimeout, () {
      if (!timeoutCompleter.isCompleted) {
        timeoutCompleter.completeError(
          TimeoutException(
            'Startup did not finish within '
            '${_startupTimeout.inSeconds} seconds.',
            _startupTimeout,
          ),
        );
      }
    });

    try {
      // Start the real work and let the timer win if it stalls. The startup
      // future keeps running after a timeout but its result is ignored.
      await Future.any<void>([_runStartup(), timeoutCompleter.future]);
      if (!mounted) return;
      setState(() {
        _starting = false;
        _startupError = null;
      });
      unawaited(_initializeBackgroundServices());
    } catch (error, stackTrace) {
      debugPrint('[AppRoot] startup failed: $error\n$stackTrace');
      if (mounted) {
        setState(() {
          _starting = false;
          _startupError = error;
        });
      }
    } finally {
      _startupTimeoutTimer?.cancel();
      _startupTimeoutTimer = null;
      _startupTimeoutCompleter = null;
      _startupInFlight = false;
    }
  }

  Future<void> _runStartup() async {
    ref.read(backupQueueControllerProvider.notifier);
    try {
      // Reopen sandboxed folders before anything reads backup sources.
      await ref.read(folderAccessServiceProvider).restoreAll();
    } on Object catch (error) {
      debugPrint('[AppRoot] folder access restore skipped: $error');
    }
    if (kIsWeb && Uri.base.queryParameters.containsKey('token')) {
      try {
        await ref
            .read(authControllerProvider.notifier)
            .completeSocialSignIn(Uri.base);
      } on Object catch (error) {
        debugPrint('[AppRoot] web social callback failed: $error');
      } finally {
        clearBrowserAuthQuery();
      }
    }
    await _resumePendingWebOAuthIfNeeded();
    await _checkRepos();
    await _syncVaultToServer();
  }

  /// Uploads the encrypted vault so a new device can fetch it. This is a
  /// best-effort background sync; the local vault remains authoritative.
  Future<void> _syncVaultToServer() async {
    final vault = ref.read(vaultServiceProvider);
    final record = vault.currentRecord;
    if (!vault.isUnlocked || record == null) return;
    final user = ref.read(authControllerProvider).asData?.value;
    if (user == null) return;
    try {
      await ref.read(vaultSyncServiceProvider).upload(record);
    } on Object catch (error) {
      debugPrint('[AppRoot] vault sync skipped: $error');
    }
  }

  void _retryStartup() {
    if (_startupInFlight) return;
    setState(() {
      _startupError = null;
      _starting = true;
      _hasRepos = null;
    });
    unawaited(_initializeServices());
  }

  Future<void> _initializeBackgroundServices() async {
    try {
      await ref.read(localNotificationServiceProvider).ensureInitialized();
      final preferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      _configurePeriodicSync(preferences);
      ref.read(folderSyncSchedulerProvider).start();
      // Backups cut short when the app last quit or crashed carry on.
      unawaited(
        ref.read(backupQueueControllerProvider.notifier).resumeInterrupted(),
      );
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.linux ||
              defaultTargetPlatform == TargetPlatform.windows)) {
        ref.read(externalChangeMonitorProvider).start();
      }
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
      await ref.read(folderSyncMetadataSyncServiceProvider).sync();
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
    // Only when the shell first appears: account syncs (launch, resume,
    // periodic) call this too, and must not move a user off their tab.
    if (hasRepos && _hasRepos != true) await _chooseLandingTab();
    if (mounted) {
      setState(() => _setHasRepos(hasRepos));
    }
  }

  void _setHasRepos(bool hasRepos) {
    if (!hasRepos) _sawNoRepos = true;
    if (hasRepos && _sawNoRepos) {
      _sawNoRepos = false;
      _offerBackupPlan = !kIsWeb;
    }
    _hasRepos = hasRepos;
  }

  /// Opens on Backup until the selected location has a version, then Files.
  /// Uses the cached snapshot list so startup never waits on storage.
  Future<void> _chooseLandingTab() async {
    try {
      final selected = await ref
          .read(repositoryConfigServiceProvider)
          .getSelectedRepository();
      final cached = selected == null
          ? null
          : await ref
                .read(repositoryMetadataStoreProvider)
                .getRepositorySnapshotData(selected.id);
      final hasVersions = (cached?.stats.totalSnapshots ?? 0) > 0;
      ref.read(threeTabIndexProvider).value = hasVersions ? 0 : 1;
    } on Object catch (error) {
      debugPrint('[AppRoot] landing tab check skipped: $error');
    }
  }

  void _finishBackupPlan() {
    ref.read(threeTabIndexProvider).value = 1;
    setState(() => _offerBackupPlan = false);
  }

  @override
  Widget build(BuildContext context) {
    // The account password guards the whole foreground app. AppRoot itself
    // stays mounted so background services are not torn down on lock/unlock;
    // only the visible subtree changes.
    return VaultGate(child: _buildAppContent());
  }

  Widget _buildAppContent() {
    if (_startupError != null) {
      return _StartupErrorView(error: _startupError!, onRetry: _retryStartup);
    }

    if (_starting || _hasRepos == null) {
      return const _StartupLoadingView();
    }

    if (_showSetupForOAuthResume) {
      return const ConnectScreen();
    }

    // Local-first: one decision, two doors. Setup/Connect remain the flows
    // behind each door, and "Add another repository" still uses ConnectScreen.
    if (_hasRepos == false) {
      return WelcomeScreen(onCompleted: _retryStartup);
    }

    if (_offerBackupPlan) {
      return _FirstBackupPlan(onDone: _finishBackupPlan);
    }

    return const ThreeTabShell();
  }
}

/// Steps 2 and 3 of first-run setup for the location just created.
class _FirstBackupPlan extends ConsumerWidget {
  const _FirstBackupPlan({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(selectedRepositoryProvider).asData?.value;
    if (repository == null) return const _StartupLoadingView();
    return Navigator(
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => BackupPlanScreen(
          repository: repository,
          firstRun: true,
          onDone: onDone,
        ),
      ),
    );
  }
}

/// HO-4 #7: the sync failure toast carries its Retry action.
@visibleForTesting
void showSyncFailedToast(
  BuildContext context, {
  required VoidCallback onRetry,
}) {
  showToneToast(
    context,
    message: 'Sync failed. Check your connection and try again.',
    type: ToneToastType.error,
    actionLabel: 'Retry',
    onAction: onRetry,
  );
}

/// Pre-shell gate layout shared by S-07 and S-08: H3 art on the left half and
/// the message in the right column on desktop; centred art above the message
/// on phones.
class _StartupGate extends StatelessWidget {
  const _StartupGate({
    required this.subject,
    required this.title,
    required this.body,
    required this.content,
    this.artSize = 176,
    this.contentGap = 34,
  });

  final ToneIllustrationSubject subject;
  final String title;
  final String body;
  final Widget Function(bool wide) content;
  final double artSize;
  final double contentGap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    if (!wide) {
      return Scaffold(
        backgroundColor: mono.canvas,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Semantics(
                liveRegion: true,
                container: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 342),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ToneIllustration(subject, size: artSize),
                      const SizedBox(height: 26),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: context.toneSheetTitle.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                          color: mono.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        body,
                        textAlign: TextAlign.center,
                        style: context.toneBody.copyWith(fontSize: 13.5),
                      ),
                      SizedBox(height: contentGap),
                      content(false),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: mono.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final leftWidth = constraints.maxWidth / 2;
            final artWidth = (leftWidth - 80).clamp(160.0, 520.0);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 60, vertical: 32),
              child: Row(
                children: [
                  Expanded(
                    child: Center(
                      child: ToneIllustration(subject, size: artWidth),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Semantics(
                          liveRegion: true,
                          container: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 30,
                                  height: 35 / 30,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -1.2,
                                  color: mono.ink,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                body,
                                style: context.toneBody.copyWith(fontSize: 14),
                              ),
                              const SizedBox(height: 30),
                              content(true),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// S-07: full-screen startup loading, labelled so a slow first launch never
/// looks like a frozen blank spinner.
class _StartupLoadingView extends StatelessWidget {
  const _StartupLoadingView();

  @override
  Widget build(BuildContext context) {
    return _StartupGate(
      subject: ToneIllustrationSubject.protected,
      title: 'Opening Syncter…',
      body: 'Checking your backups and settings.',
      content: (wide) => wide
          ? const ToneProgressBar(value: 0.45, height: 4)
          : const Center(
              child: SizedBox(
                width: 200,
                child: ToneProgressBar(value: 0.45, height: 4),
              ),
            ),
    );
  }
}

/// S-08: startup failure or the 20-second timeout, with Try again and the
/// Details disclosure.
class _StartupErrorView extends StatefulWidget {
  const _StartupErrorView({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  State<_StartupErrorView> createState() => _StartupErrorViewState();
}

class _StartupErrorViewState extends State<_StartupErrorView> {
  bool _showDetails = false;

  @override
  Widget build(BuildContext context) {
    final details = uiErrorDetails(widget.error).trim();
    return _StartupGate(
      subject: ToneIllustrationSubject.error,
      artSize: 220,
      contentGap: 20,
      title: "Syncter couldn't open",
      body:
          'Something went wrong while loading your backups. '
          'Your data has not been changed.',
      content: (wide) {
        final column = Column(
          crossAxisAlignment: wide
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 220,
              child: ToneButton(
                label: 'Try again',
                icon: 'refresh-cw',
                expand: true,
                onPressed: widget.onRetry,
              ),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => setState(() => _showDetails = !_showDetails),
              style: TextButton.styleFrom(
                foregroundColor: context.mono.muted,
                textStyle: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13.5,
                  height: 20 / 13.5,
                  fontWeight: FontWeight.w600,
                ),
                minimumSize: const Size(48, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(_showDetails ? 'Hide details' : 'Details'),
            ),
            if (_showDetails && details.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.mono.canvas,
                  border: Border.all(color: context.mono.line),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      details,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        height: 16 / 11,
                        color: context.mono.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
        return wide
            ? Align(alignment: Alignment.centerLeft, child: column)
            : column;
      },
    );
  }
}
