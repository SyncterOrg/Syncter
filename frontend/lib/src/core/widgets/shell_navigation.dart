import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/backup/presentation/backup_screen.dart';
import '../../features/connections/presentation/connect_screen.dart';
import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/dashboard/domain/repository_config.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/dashboard/presentation/repository_detail_screen.dart';
import '../../features/restore/presentation/restore_screen.dart';
import '../../features/settings/presentation/repository_settings_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../platform/repository_capabilities.dart';
import 'app_shell.dart';

/// Opens one of the top-level destinations with the persistent [AppShell]
/// around it so the adaptive navigation bar/rail survives the route change.
///
/// The repository is resolved with the same rules the dashboard uses: the
/// selected repository when it is usable, otherwise the first usable one.
/// Backup, restore, and browse need a usable repository; when none exists a
/// snackbar offers the "Add another repository" flow. Settings always opens.
///
/// By default the destination replaces the current shell route so switching
/// destinations does not grow the stack. The app's home route is never
/// replaced — that would dispose [AppRoot] and its background sync — so a
/// destination opened from Home is pushed instead.
void openShellDestination(
  BuildContext context,
  WidgetRef ref,
  AppDestination destination, {
  RepositoryConfig? repository,
  bool replace = true,
}) {
  final navigator = Navigator.of(context);

  if (destination == AppDestination.dashboard) {
    final currentRoute = ModalRoute.of(context);
    // The app's home route is the dashboard already; do not rebuild it.
    if (currentRoute?.settings.name == Navigator.defaultRouteName) {
      return;
    }
    if (navigator.canPop()) {
      navigator.popUntil((route) => route.isFirst);
      return;
    }
    // Only an unusual entry path can leave a shell as the root route. In
    // that case a fresh dashboard replaces it. An unknown route (for example
    // the palette's overlay context) is treated as already-home.
    if (currentRoute != null) {
      navigator.pushReplacement(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: 'shell-dashboard'),
          builder: (_) => const DashboardScreen(),
        ),
      );
    }
    return;
  }

  final resolvedRepository = destination == AppDestination.settings
      ? null
      : _resolveUsableRepository(ref, preferred: repository);

  if (destination != AppDestination.settings && resolvedRepository == null) {
    _showConnectSnackBar(context);
    return;
  }

  final Widget? screen;
  switch (destination) {
    case AppDestination.dashboard:
      return;
    case AppDestination.backup:
      screen = BackupScreen(repository: resolvedRepository);
      break;
    case AppDestination.restore:
      screen = RestoreScreen(repository: resolvedRepository);
      break;
    case AppDestination.browse:
      screen = resolvedRepository == null
          ? null
          : RepositoryDetailScreen(repository: resolvedRepository);
      break;
    case AppDestination.settings:
      screen = const SettingsScreen();
      break;
  }

  if (screen == null) {
    _showConnectSnackBar(context);
    return;
  }

  _pushShellRoute(
    navigator: navigator,
    destination: destination,
    child: screen,
    replace: _shouldReplaceCurrentRoute(context, replace),
  );
}

/// Opens the selected repository's settings inside the persistent shell.
///
/// Used by commands whose real action lives in repository settings (for
/// example pruning unused data) so those screens keep the navigation surface.
void openShellRepositorySettings(BuildContext context, WidgetRef ref) {
  final repository = _resolveUsableRepository(ref);
  if (repository == null) {
    _showConnectSnackBar(context);
    return;
  }

  _pushShellRoute(
    navigator: Navigator.of(context),
    destination: AppDestination.browse,
    child: RepositorySettingsScreen(repository: repository),
    replace: _shouldReplaceCurrentRoute(context, true),
  );
}

/// Replaces the current route only when it is one of the app's own shell
/// routes. Home (`/`) and unknown/overlay contexts are pushed onto instead.
bool _shouldReplaceCurrentRoute(BuildContext context, bool replace) {
  if (!replace) return false;
  final route = ModalRoute.of(context);
  if (route == null) {
    // The palette invokes commands from its overlay context after it has left
    // the navigator. Replace a shell/sub-route underneath, but never the
    // app's single Home route.
    return Navigator.of(context).canPop();
  }
  final name = route.settings.name;
  return name != Navigator.defaultRouteName && name != 'commandPalette';
}

RepositoryConfig? _resolveUsableRepository(
  WidgetRef ref, {
  RepositoryConfig? preferred,
}) {
  if (preferred != null &&
      RepositoryCapabilities.describe(preferred).isAvailable) {
    return preferred;
  }

  final repositories = ref.read(repositoriesProvider).asData?.value;
  if (repositories == null || repositories.isEmpty) {
    return null;
  }

  final selectedId = ref.read(selectedRepositoryIdProvider);
  if (selectedId != null && selectedId.trim().isNotEmpty) {
    for (final repository in repositories) {
      if (repository.id == selectedId &&
          RepositoryCapabilities.describe(repository).isAvailable) {
        return repository;
      }
    }
  }

  return RepositoryCapabilities.firstUsableRepository(repositories);
}

void _pushShellRoute({
  required NavigatorState navigator,
  required AppDestination destination,
  required Widget child,
  required bool replace,
}) {
  final route = MaterialPageRoute<void>(
    settings: RouteSettings(name: 'shell-${destination.name}'),
    builder: (_) =>
        _ShellDestinationRoute(destination: destination, child: child),
  );

  if (replace) {
    navigator.pushReplacement(route);
  } else {
    navigator.push(route);
  }
}

void _showConnectSnackBar(BuildContext context) {
  final navigator = Navigator.of(context);
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: const Text('Connect an available repository to continue.'),
      action: SnackBarAction(
        label: 'Connect',
        onPressed: () => navigator.push(
          MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
        ),
      ),
    ),
  );
}

/// Keeps the shell mounted for a non-home destination and forwards subsequent
/// top-level selections through [openShellDestination].
class _ShellDestinationRoute extends ConsumerWidget {
  const _ShellDestinationRoute({
    required this.destination,
    required this.child,
  });

  final AppDestination destination;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppShell(
      selectedDestination: destination,
      onDestinationSelected: (next) => openShellDestination(context, ref, next),
      child: child,
    );
  }
}
