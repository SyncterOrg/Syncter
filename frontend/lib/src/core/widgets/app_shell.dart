import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Destinations available in the adaptive top-level navigation.
enum AppDestination { dashboard, backup, restore, browse, settings }

/// Uses a bottom navigation surface on compact windows and a rail once there
/// is room. iOS receives a native tab bar; Material platforms receive their
/// native Material 3 navigation components.
class AppShell extends StatelessWidget {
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
  Widget build(BuildContext context) {
    if (onDestinationSelected == null) return child;

    final colorScheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;

    if (width < 720) {
      final navigation = isIos
          ? MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: CupertinoTabBar(
                currentIndex: selectedDestination.index,
                onTap: (index) {
                  onDestinationSelected?.call(AppDestination.values[index]);
                },
                activeColor: colorScheme.primary,
                inactiveColor: colorScheme.onSurfaceVariant,
                backgroundColor: colorScheme.surface,
                items: _cupertinoItems,
              ),
            )
          : NavigationBar(
              selectedIndex: selectedDestination.index,
              onDestinationSelected: (index) {
                onDestinationSelected?.call(AppDestination.values[index]);
              },
              destinations: _materialDestinations,
            );

      return Column(
        children: [
          Expanded(child: child),
          ColoredBox(
            color: colorScheme.surface,
            child: SafeArea(top: false, child: navigation),
          ),
        ],
      );
    }

    return Row(
      children: [
        SafeArea(
          right: false,
          child: NavigationRail(
            selectedIndex: selectedDestination.index,
            onDestinationSelected: (index) {
              onDestinationSelected?.call(AppDestination.values[index]);
            },
            backgroundColor: colorScheme.surface,
            indicatorColor: colorScheme.primary.withValues(alpha: 0.14),
            leading: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _SyncterMark(colorScheme: colorScheme),
            ),
            labelType: NavigationRailLabelType.all,
            destinations: _railDestinations,
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(child: child),
      ],
    );
  }

  static const _materialDestinations = <NavigationDestination>[
    NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: 'Home'),
    NavigationDestination(icon: Icon(Icons.backup_rounded), label: 'Backup'),
    NavigationDestination(icon: Icon(Icons.restore_rounded), label: 'Restore'),
    NavigationDestination(
      icon: Icon(Icons.folder_open_rounded),
      label: 'Browse',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_rounded),
      label: 'Settings',
    ),
  ];

  static const _railDestinations = <NavigationRailDestination>[
    NavigationRailDestination(
      icon: Icon(Icons.dashboard_rounded),
      label: Text('Home'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.backup_rounded),
      label: Text('Backup'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.restore_rounded),
      label: Text('Restore'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.folder_open_rounded),
      label: Text('Browse'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.settings_rounded),
      label: Text('Settings'),
    ),
  ];

  static const _cupertinoItems = <BottomNavigationBarItem>[
    BottomNavigationBarItem(
      icon: Icon(CupertinoIcons.house_fill),
      label: 'Home',
    ),
    BottomNavigationBarItem(
      icon: Icon(CupertinoIcons.cloud_upload_fill),
      label: 'Backup',
    ),
    BottomNavigationBarItem(
      icon: Icon(CupertinoIcons.arrow_counterclockwise),
      label: 'Restore',
    ),
    BottomNavigationBarItem(
      icon: Icon(CupertinoIcons.folder_fill),
      label: 'Browse',
    ),
    BottomNavigationBarItem(
      icon: Icon(CupertinoIcons.settings_solid),
      label: 'Settings',
    ),
  ];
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
      child: Icon(Icons.sync_rounded, size: 18, color: colorScheme.primary),
    );
  }
}
