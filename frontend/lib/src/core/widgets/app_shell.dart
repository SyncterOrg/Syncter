import 'package:flutter/material.dart';

import '../platform_detection.dart';

/// Destinations available in the desktop navigation rail.
enum AppDestination { dashboard, backup, restore, browse, settings }

/// Wraps a child with a [NavigationRail] on desktop platforms.
///
/// On mobile/web this widget passes through the child unchanged.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.child,
    this.selectedDestination = AppDestination.dashboard,
    this.onDestinationSelected,
  });

  final Widget child;
  final AppDestination selectedDestination;
  final ValueChanged<AppDestination>? onDestinationSelected;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform()) return widget.child;

    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        NavigationRail(
          selectedIndex: widget.selectedDestination.index,
          onDestinationSelected: (index) {
            widget.onDestinationSelected
                ?.call(AppDestination.values[index]);
          },
          backgroundColor: colorScheme.surface,
          indicatorColor: colorScheme.primary.withValues(alpha: 0.14),
          leading: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _SyncterMark(colorScheme: colorScheme),
          ),
          labelType: NavigationRailLabelType.all,
          destinations: const [
            NavigationRailDestination(
              icon: Icon(Icons.dashboard_rounded),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: Text('Dashboard'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.backup_rounded),
              selectedIcon: Icon(Icons.backup_rounded),
              label: Text('Backup'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.restore_rounded),
              selectedIcon: Icon(Icons.restore_rounded),
              label: Text('Restore'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.folder_open_rounded),
              selectedIcon: Icon(Icons.folder_open_rounded),
              label: Text('Browse'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.settings_rounded),
              selectedIcon: Icon(Icons.settings_rounded),
              label: Text('Settings'),
            ),
          ],
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(child: widget.child),
      ],
    );
  }
}

class _SyncterMark extends StatelessWidget {
  const _SyncterMark({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: colorScheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.sync_rounded,
        size: 18,
        color: colorScheme.primary,
      ),
    );
  }
}
