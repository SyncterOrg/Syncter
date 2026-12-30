import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'core/database/app_database.dart'
    show NewerDatabaseException, OlderDatabaseException;
import 'core/database/external_change_monitor.dart';
import 'core/desktop/desktop_shell_provider.dart';
import 'core/ffi/scheduler_lifecycle.dart';
import 'core/notifications/local_notification_service.dart';
import 'core/notifications/root_navigator_key.dart';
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
import 'core/widgets/tone/tone_tap_target.dart';
import 'core/widgets/tone/tone_toast.dart';
import 'core/widgets/tone/tone_tokens.dart';
import 'features/account/presentation/new_backup_palette.dart';
import 'features/account/application/account_pass_runner.dart';
import 'features/account/application/account_session_ended.dart';
import 'features/account/application/account_status_provider.dart';
import 'features/account/application/opened_invites.dart';
import 'features/account/application/used_without_account.dart';
import 'features/account/data/engine_account.dart';
import 'features/account/presentation/account_flow.dart';
import 'features/account/presentation/add_device_screen.dart';
import 'features/account/presentation/approval_watcher.dart';
import 'features/account/presentation/first_run_screen.dart';
import 'features/account/presentation/recovery_key_settings_screen.dart';
import 'features/account/presentation/sign_in_screen.dart';
import 'features/account/presentation/sign_out_sheet.dart';
import 'features/account/presentation/sign_up_screen.dart';
import 'features/account/presentation/team_join_screens.dart';
import 'features/account/presentation/vault_gate.dart';
import 'features/app_lock/application/app_lock_controller.dart';
import 'features/app_lock/presentation/app_lock_screens.dart';
import 'features/activity/application/keep_running_jobs.dart';
import 'features/activity/application/settings_sync_job.dart';
import 'features/backup/application/backup_queue_controller.dart';
import 'features/backup/data/backup_settings_writer.dart';
import 'features/backup/presentation/backup_plan_screen.dart';
import 'features/backup/presentation/backup_screen.dart';
import 'features/connections/presentation/connect_screen.dart';
import 'features/dashboard/application/repository_browser_controller.dart';
import 'features/dashboard/application/snapshot_version_controller.dart';
import 'features/dashboard/data/repository_config_service.dart';
import 'features/dashboard/data/repository_metadata_cache_service.dart';
import 'features/dashboard/domain/repository_config.dart';
import 'features/dashboard/presentation/activity_screen.dart';
import 'features/dashboard/presentation/repository_detail_screen.dart';
import 'features/files/application/files_providers.dart';
import 'features/folder_sync/application/folder_sync_conflicts.dart';
import 'features/folder_sync/application/folder_sync_scheduler.dart';
import 'features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'features/permissions/data/folder_permission_service.dart';
import 'features/restore/application/restore_controller.dart';
import 'features/restore/presentation/restore_screen.dart';
import 'features/settings/data/backup_defaults_service.dart';
import 'features/settings/data/sync_preferences_service.dart';
import 'features/settings/presentation/repository_settings_screen.dart';
import 'features/setup/data/pending_oauth_session_service.dart';
import 'features/sharing/data/sharing_service.dart';
import 'features/sync/application/background_worker.dart';
import 'features/sync/application/phone_scheduler.dart';
import 'features/sync/application/sync_job_queue.dart';
import 'features/sync/data/synced_settings_sync_service.dart';
import 'features/sync/presentation/sync_conflicts_screen.dart';
import 'features/welcome/presentation/welcome_screen.dart';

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
      navigatorKey: rootNavigatorKey,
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
          navigatorKey: rootNavigatorKey,
          child: content,
        );

        Widget root;
        if (!isDesktopPlatform()) {
          // Phones: tapping outside a field puts the keyboard away, so it
          // never hides the button the user is reaching for.
          root = GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: app,
          );
        } else {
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
          root = _OverlayHost(child: framed);
        }

        // The approval sheet and the optional lock sit above every route; the
        // lock covers the screens, not the background work.
        root = AppLockGate(child: AccountApprovalWatcher(child: root));

        // One system-bar style at the app root. Theme.of resolves the saved
        // theme mode (dark, light or system) here, so the setting wins over the
        // system appearance on every screen and every route.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _systemUiOverlayStyle(Theme.of(context).brightness),
          child: root,
        );
      },
      home: const AppRoot(),
    );
  }
}

/// Transparent status bar and a navigation bar in the canvas colour, with icons
/// that contrast with [brightness].
SystemUiOverlayStyle _systemUiOverlayStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final icons = dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: dark
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF),
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
  );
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

  NavigatorState? get _navigator => widget.navigatorKey.currentState;

  BuildContext? get _navigatorContext => _navigator?.overlay?.context;

  /// Context under the root navigator's overlay for toasts and undo flows.
  BuildContext? get _toastContext =>
      rootToastAnchorKey.currentContext ?? _navigatorContext;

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
    final signedIn =
        ref.read(engineAccountStatusProvider).asData?.value.signedIn ?? false;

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
      ...newBackupPaletteCommands(
        ref,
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
          onInvoke: () => _afterPaletteDismiss(() {
            final context = _navigatorContext;
            if (context != null) unawaited(showSignOutSheet(context));
          }),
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
    await ref.read(settingsSyncJobProvider.notifier).run();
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

  void _showMessage(
    String message, {
    ToneToastType type = ToneToastType.info,
    String? sub,
  }) {
    if (!mounted) return;
    final context = _toastContext;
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

    // Do not let app-wide shortcuts bypass the vault gate or the app lock. The
    // palette opens repository and onboarding routes, so it stays dormant while
    // either is closed.
    final shortcutsEnabled =
        ref.watch(vaultGateControllerProvider) == VaultGateState.unlocked &&
        !ref.watch(appLockControllerProvider.select((lock) => lock.covered));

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
  int? _periodicSyncMinutes;
  ProviderSubscription<AsyncValue<SyncPreferences>>?
  _syncPreferencesSubscription;
  ProviderSubscription<VaultGateState>? _vaultGateSubscription;
  ProviderSubscription<AsyncValue<List<RepositoryConfig>>>?
  _repositoriesSubscription;
  ProviderSubscription<AsyncValue<EngineAccountStatus>>? _accountSubscription;
  StreamSubscription<String>? _inviteSubscription;
  bool _servicesStarted = false;
  bool _syncInFlight = false;
  bool _askedToSignInAgain = false;
  bool _shareKeySent = false;
  // Whether the account's keys were open here at the last status.
  bool? _accountOpen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configureSyncListeners();
    _inviteSubscription = ref.read(openedInvitesProvider).listen((token) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => JoinInviteScreen(token: token)),
      );
    });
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
    _accountSubscription = ref.listenManual(
      engineAccountStatusProvider,
      _onAccountStatus,
      fireImmediately: true,
    );
    if (!vaultGateBlocksApp(ref)) _startServicesOnce();
    _vaultGateSubscription = ref.listenManual(vaultGateControllerProvider, (
      previous,
      next,
    ) {
      if (vaultGateBlocksApp(ref)) return;
      if (!_servicesStarted) return _startServicesOnce();
      unawaited(ref.read(continueTransfersProvider)());
    });
  }

  void _startServicesOnce() {
    if (_servicesStarted) return;
    _servicesStarted = true;
    unawaited(_startAccount());
    unawaited(_initializeServices());
  }

  /// The first account pass, then the work that needs its result.
  Future<void> _startAccount() async {
    try {
      // Read before the pass: a pass keeps the engine's account busy while it
      // talks to the server, and the first screen waits for the status.
      await ref.read(engineAccountStatusProvider.future);
    } on Object catch (error) {
      debugPrint('[AppRoot] account status skipped: ${error.runtimeType}');
    }
    if (!mounted) return;
    await ref.read(accountPassRunnerProvider).run();
    if (!mounted) return;
    // After the pass: backups of a workspace that is gone have left the list.
    await ref.read(backupSettingsWriterProvider).writeAllSaved();
    if (mounted) await _finishAccountSetup();
    if (!kIsWeb && mounted) await _removeOldRecoveryKeys();
  }

  /// A recovery key that was replaced still opens the backups that could not
  /// be reached at that moment. They are tried again at each start.
  Future<void> _removeOldRecoveryKeys() async {
    try {
      final left = await ref
          .read(engineVaultProvider)
          .finishRecoveryKeyRemovals();
      if (left > 0) debugPrint('[AppRoot] old recovery keys left: $left');
    } on Object catch (error) {
      debugPrint('[AppRoot] old recovery keys kept: ${error.runtimeType}');
    }
  }

  /// Opens what a signed-in person still has to do before their account works
  /// here: confirm the email, add this device, or save the recovery key. Once
  /// per start; Settings keeps a note about it.
  Future<void> _finishAccountSetup() async {
    final EngineAccountStatus status;
    try {
      ref.invalidate(engineAccountStatusProvider);
      status = await ref.read(engineAccountStatusProvider.future);
    } on Object catch (error) {
      debugPrint('[AppRoot] account setup skipped: ${error.runtimeType}');
      return;
    }
    if (!mounted || !status.signedIn || status.sessionExpired) return;
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null || navigator.canPop()) return;
    final keysMissing = ref.read(accountKeysMissingProvider);
    final Widget screen;
    if (!status.emailVerified) {
      screen = SignUpScreen(confirmEmail: status.email);
    } else if (keysMissing) {
      screen = const AddDeviceScreen(signedInBefore: true);
    } else if (status.recoveryKeyUnconfirmed) {
      screen = const RecoveryKeySettingsScreen();
    } else {
      return;
    }
    unawaited(navigator.push(accountFlowRoute((_) => screen)));
  }

  /// Asks a person whose session ended to sign in again, once until they do.
  void _onAccountStatus(
    AsyncValue<EngineAccountStatus>? previous,
    AsyncValue<EngineAccountStatus> next,
  ) {
    final status = next.value;
    if (status == null) return;
    if (status.signedIn &&
        previous?.value?.signedIn == false &&
        _hasRepos == false) {
      // The tabs show for the first time: start on the backups.
      ref.read(threeTabIndexProvider).value = 1;
    }
    if (status.signedIn && status.emailVerified && !status.sessionExpired) {
      unawaited(_sendShareKey());
    } else {
      _shareKeySent = false;
    }
    final open =
        status.signedIn &&
        !status.sessionExpired &&
        !ref.read(accountKeysMissingProvider);
    if (open && _accountOpen == false) {
      unawaited(ref.read(continueTransfersProvider)());
    }
    _accountOpen = open;
    if (!status.sessionExpired) {
      _askedToSignInAgain = false;
      return;
    }
    if (_askedToSignInAgain) return;
    _askedToSignInAgain = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        rootNavigatorKey.currentState?.push(
          accountFlowRoute(
            (_) => SignInScreen(email: status.email, sessionEnded: true),
          ),
        ),
      );
    });
  }

  /// People can share only with a device whose sharing key the server knows. It
  /// is sent once per start and sign-in; after a failure the next account
  /// status tries again.
  Future<void> _sendShareKey() async {
    if (_shareKeySent) return;
    _shareKeySent = true;
    try {
      await ref.read(sharingServiceProvider).publishIdentity();
    } on Object catch (error) {
      _shareKeySent = false;
      debugPrint('[AppRoot] sharing key not sent: ${error.runtimeType}');
    }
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
    _repositoriesSubscription?.close();
    _accountSubscription?.close();
    unawaited(_inviteSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (kIsWeb) ref.read(folderSyncSchedulerProvider).stop();
      unawaited(ref.read(engineVaultProvider).writePhoneCopy());
      // A schedule may be new or gone since the app opened.
      if (isPhonePlatform()) {
        unawaited(scheduleBackgroundWork(ref.read(phoneSchedulerProvider)));
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      // Native platforms run scheduled work in the Go scheduler service; the
      // browser keeps the Dart timers.
      if (kIsWeb) {
        ref.read(folderSyncSchedulerProvider).start();
        ref.read(syncJobQueueProvider).startPeriodicEvaluation();
        unawaited(ref.read(folderSyncSchedulerProvider).runDue());
      }
      if (_servicesStarted) {
        unawaited(ref.read(accountPassRunnerProvider).run());
        if (isPhonePlatform()) {
          unawaited(ref.read(phoneSchedulerProvider).refresh());
        }
      }
      unawaited(_runSyncOnResumeIfNeeded());
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    // Computers ask first while work runs, and stop the scheduler on yes.
    if (!kIsWeb && isDesktopPlatform()) {
      final allowed = await ref.read(desktopShellProvider).allowExit();
      return allowed ? AppExitResponse.exit : AppExitResponse.cancel;
    }
    try {
      await ref.read(schedulerLifecycleProvider).stop(reason: 'quit');
    } on Object catch (error) {
      debugPrint('[AppRoot] scheduler stop skipped: ${error.runtimeType}');
    }
    return AppExitResponse.exit;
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
      // The vault and the picked folders are open now.
      unawaited(ref.read(continueTransfersProvider)());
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
      await ref.read(folderPermissionServiceProvider).holdAll();
    } on Object catch (error) {
      debugPrint('[AppRoot] folder access restore skipped: $error');
    }
    await _checkRepos();
    await _resumePendingWebOAuthIfNeeded();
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

  /// Opens the page of the backup that a tapped notification names, or the
  /// Backup tab without one.
  Future<void> _openBackup(String id) async {
    if (!mounted) return;
    ref.read(threeTabIndexProvider).value = 1;
    rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    try {
      final backup = await ref
          .read(repositoryConfigServiceProvider)
          .getRepository(id);
      // After a cold start the next frame brings the tabs.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || backup == null) return;
      ref.read(selectedRepositoryIdProvider.notifier).set(backup.id);
      final navigator = backupNavigatorKey.currentState;
      navigator?.popUntil((route) => route.isFirst);
      unawaited(
        navigator?.push(
          MaterialPageRoute<void>(
            builder: (_) => RepositoryDetailScreen(repository: backup),
          ),
        ),
      );
    } on Object catch (error) {
      debugPrint('[AppRoot] backup not opened: ${error.runtimeType}');
    }
  }

  Future<void> _initializeBackgroundServices() async {
    final notifications = ref.read(localNotificationServiceProvider);
    notifications.onBackupTap = (id) => unawaited(_openBackup(id));
    try {
      await notifications.ensureInitialized();
    } on Object catch (error) {
      // Work goes on without notifications.
      debugPrint('[AppRoot] notifications skipped: $error');
    }
    try {
      final preferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      _configurePeriodicSync(preferences);
      if (kIsWeb) {
        ref.read(folderSyncSchedulerProvider).start();
        ref.read(syncJobQueueProvider).startPeriodicEvaluation();
      }
      if (isPhonePlatform()) {
        ref.listenManual(keepRunningJobsProvider, (_, _) {});
        // Reports stopped syncs and failed backups, and opens a tapped one.
        ref.read(syncJobQueueProvider);
        final phone = ref.read(phoneSchedulerProvider);
        unawaited(phone.start());
        unawaited(scheduleBackgroundWork(phone));
      }
      // Backups cut short when the app last quit or crashed carry on.
      unawaited(
        ref.read(backupQueueControllerProvider.notifier).resumeInterrupted(),
      );
      // Paused restores and downloads resume on the next app launch.
      unawaited(ref.read(restoreControllerProvider.notifier).resumePending());
      unawaited(
        ref.read(extractProgressControllerProvider.notifier).resumePending(),
      );
      if (!kIsWeb) {
        // Go writes the vault and SQLite from another connection too; phones
        // watch for those changes while the app is alive.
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
    final minutes = preferences.periodicSyncEnabled && !_showSetupForOAuthResume
        ? preferences.periodicIntervalMinutes
        : null;
    // The settings are read again after every change by the engine. Starting
    // over each time would put the next sync off for ever.
    if (minutes == _periodicSyncMinutes) return;
    _periodicSyncMinutes = minutes;
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
    if (minutes == null) return;

    _periodicSyncTimer = Timer.periodic(
      Duration(minutes: minutes),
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
      await ref.read(folderSyncMetadataSyncServiceProvider).sync();
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(syncPreferencesControllerProvider);
      ref.invalidate(appearanceSettingsControllerProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      await _checkRepos();
    } finally {
      _syncInFlight = false;
    }
  }

  /// A sign-in at a storage provider leaves the page on the web and comes back
  /// here. The page that finishes it opens on top of the home page, so its
  /// Back and Cancel lead somewhere.
  Future<void> _resumePendingWebOAuthIfNeeded() async {
    if (!kIsWeb) {
      return;
    }

    final answer = Uri.base;
    final query = answer.queryParameters;
    if (!query.containsKey('code') && !query.containsKey('error')) {
      return;
    }

    final sessions = ref.read(pendingOAuthSessionServiceProvider);
    final pending = await sessions.load();
    if (pending == null) {
      return;
    }
    final backupId = pending.reconnectRepositoryId;
    final backup = backupId == null
        ? null
        : await ref
              .read(repositoryConfigServiceProvider)
              .getRepository(backupId);
    if (backupId != null && backup == null) {
      // The backup to reconnect was removed meanwhile.
      await sessions.clear();
      return;
    }
    if (!mounted) return;

    setState(() => _showSetupForOAuthResume = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_showWebSignIn(answer, backup));
    });
  }

  Future<void> _showWebSignIn(Uri answer, RepositoryConfig? backup) async {
    final reconnected = await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(
        builder: (_) =>
            ConnectScreen(webReturn: answer, reconnectRepository: backup),
      ),
    );
    if (!mounted) return;
    setState(() => _showSetupForOAuthResume = false);
    final preferences = ref.read(syncPreferencesControllerProvider).value;
    if (preferences != null) _configurePeriodicSync(preferences);
    if (reconnected is RepositoryConfig) {
      ref.invalidate(repositoriesProvider);
      ref.invalidate(repositoryStatsProvider(reconnected));
    }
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
      // Steps 2 and 3 follow the first-run screen. A signed-in person makes the
      // backup inside the tabs, which stay.
      _offerBackupPlan = !kIsWeb && !_signedIn;
    }
    _hasRepos = hasRepos;
  }

  bool get _signedIn =>
      ref.read(engineAccountStatusProvider).value?.signedIn ?? false;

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
    //
    // Watched here so the end of a session is heard on every screen.
    ref.watch(accountSessionEndedProvider);
    return KeyedSubtree(
      key: rootToastAnchorKey,
      child: VaultGate(child: _buildAppContent()),
    );
  }

  Widget _buildAppContent() {
    if (_startupError != null) {
      return StartupErrorView(error: _startupError!, onRetry: _retryStartup);
    }

    if (_starting || _hasRepos == null) {
      return const StartupLoadingView();
    }

    // The tabs need something to show: backups on this device, or an account
    // with its backups on other devices and its workspaces.
    final account = ref.watch(engineAccountStatusProvider);
    if (_hasRepos == false && !(account.value?.signedIn ?? false)) {
      final alone = ref.watch(usedWithoutAccountProvider);
      if (alone.isLoading || (account.isLoading && !account.hasValue)) {
        return const StartupLoadingView();
      }
      if (!(alone.value ?? false)) {
        return FirstRunScreen(
          sessionEnded: ref.watch(accountSessionEndedProvider),
        );
      }
      // Local-first: one decision, two doors. Setup/Connect remain the flows
      // behind each door, and "Add another repository" still uses ConnectScreen.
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
    if (repository == null) return const StartupLoadingView();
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

/// The sync failure toast carries its Retry action.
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

/// Pre-shell gate layout shared by the two startup screens: art on the left half and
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
              padding: const EdgeInsets.symmetric(horizontal: 60),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 40),
                      child: Center(
                        child: ToneIllustration(subject, size: artWidth),
                      ),
                    ),
                  ),
                  Expanded(
                    // The design centres the gate block between the title bar
                    // and the bottom edge (y 140–860 on a 900 px window).
                    child: Padding(
                      padding: const EdgeInsets.only(top: 55),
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
                                const SizedBox(height: 10),
                                Text(
                                  body,
                                  style: context.toneBody.copyWith(
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 30),
                                content(true),
                              ],
                            ),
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

/// Full-screen startup loading, labelled so a slow first launch never
/// looks like a frozen blank spinner.
class StartupLoadingView extends StatelessWidget {
  const StartupLoadingView({super.key});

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

/// Startup failure or the 20-second timeout, with Try again and the
/// Details disclosure.
class StartupErrorView extends StatefulWidget {
  const StartupErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final VoidCallback onRetry;

  @override
  State<StartupErrorView> createState() => StartupErrorViewState();
}

class StartupErrorViewState extends State<StartupErrorView> {
  bool _showDetails = false;

  @override
  Widget build(BuildContext context) {
    final details = uiErrorDetails(widget.error).trim();
    return _StartupGate(
      subject: ToneIllustrationSubject.error,
      artSize: 220,
      contentGap: 20,
      title: "Syncter couldn't open",
      body: NewerDatabaseException.isCauseOf(widget.error)
          ? 'A newer version of Syncter was used on this device. '
                'Update Syncter to open it. Your data has not been changed.'
          : OlderDatabaseException.isCauseOf(widget.error)
          ? 'This version of Syncter cannot open the data on this device. '
                'Your data has not been changed.'
          : 'Something went wrong while loading your backups. '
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
            Semantics(
              button: true,
              label: _showDetails ? 'Hide details' : 'Details',
              excludeSemantics: true,
              onTap: () => setState(() => _showDetails = !_showDetails),
              child: ToneTapTarget(
                minSize: 44,
                layoutHeight: 20,
                child: InkWell(
                  onTap: () => setState(() => _showDetails = !_showDetails),
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 20,
                    child: Text(
                      _showDetails ? 'Hide details' : 'Details',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13.5,
                        height: 20 / 13.5,
                        fontWeight: FontWeight.w600,
                        color: context.mono.muted,
                      ),
                    ),
                  ),
                ),
              ),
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
