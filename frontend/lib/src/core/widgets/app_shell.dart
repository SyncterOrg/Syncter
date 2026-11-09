import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'quiet_ui.dart';

/// Destinations available in the adaptive top-level navigation.
enum AppDestination { dashboard, backup, restore, browse, settings }

/// Uses a quiet bottom navigation surface on compact windows and a rail once
/// there is room. iOS receives a native tab bar; Material platforms receive
/// their native Material 3 navigation components.
///
/// The chrome stays monochrome: the canvas is the page background, selection
/// is a 7% ink background plus a weight/ink change, and a single hairline
/// separates the rail from content.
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

    final width = MediaQuery.sizeOf(context).width;
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;

    if (width < 720) {
      final navigation = isIos
          ? _buildCupertinoBar(context)
          : _buildMaterialBar(context);

      Widget bar = ColoredBox(
        color: context.quietCanvas,
        child: SafeArea(top: false, child: navigation),
      );

      // The Cupertino bar paints its own top hairline; Material needs one.
      // Paint it in the foreground so the bar's canvas does not cover it.
      if (!isIos) {
        bar = DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: bar,
        );
      }

      return Column(
        children: [
          Expanded(child: child),
          bar,
        ],
      );
    }

    return Row(
      children: [
        ColoredBox(
          color: context.quietCanvas,
          child: SafeArea(
            right: false,
            child: NavigationRail(
              selectedIndex: selectedDestination.index,
              onDestinationSelected: (index) {
                onDestinationSelected?.call(AppDestination.values[index]);
              },
              backgroundColor: context.quietCanvas,
              useIndicator: false,
              selectedIconTheme: IconThemeData(
                size: 20,
                color: context.quietInk,
              ),
              unselectedIconTheme: IconThemeData(
                size: 20,
                color: context.quietMuted,
              ),
              selectedLabelTextStyle: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: context.quietInk,
              ),
              unselectedLabelTextStyle: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: context.quietMuted,
              ),
              leading: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SvgPicture.asset(
                  'assets/brand/syncter-logo.svg',
                  width: 20,
                  height: 20,
                ),
              ),
              labelType: NavigationRailLabelType.all,
              destinations: _railDestinations,
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: context.quietHair),
        Expanded(child: child),
      ],
    );
  }

  Widget _buildMaterialBar(BuildContext context) {
    return NavigationBarTheme(
      data: NavigationBarThemeData(
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: selected ? context.quietInk : context.quietMuted,
          );
        }),
      ),
      child: NavigationBar(
        selectedIndex: selectedDestination.index,
        onDestinationSelected: (index) {
          onDestinationSelected?.call(AppDestination.values[index]);
        },
        destinations: _materialDestinations,
        backgroundColor: context.quietCanvas,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        indicatorColor: context.quietInk.withValues(alpha: 0.07),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            height: 1.3,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? context.quietInk : context.quietMuted,
          );
        }),
      ),
    );
  }

  Widget _buildCupertinoBar(BuildContext context) {
    final cupertinoTheme = CupertinoTheme.of(context);

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: CupertinoTheme(
        data: cupertinoTheme.copyWith(
          textTheme: cupertinoTheme.textTheme.copyWith(
            tabLabelTextStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        child: CupertinoTabBar(
          currentIndex: selectedDestination.index,
          onTap: (index) {
            onDestinationSelected?.call(AppDestination.values[index]);
          },
          activeColor: context.quietInk,
          inactiveColor: context.quietMuted,
          backgroundColor: context.quietCanvas,
          border: Border(top: BorderSide(color: context.quietHair)),
          iconSize: 20,
          items: _cupertinoItems,
        ),
      ),
    );
  }

  static const _materialDestinations = <NavigationDestination>[
    NavigationDestination(
      icon: Icon(Icons.dashboard_rounded, size: 20),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(Icons.backup_rounded, size: 20),
      label: 'Backup',
    ),
    NavigationDestination(
      icon: Icon(Icons.restore_rounded, size: 20),
      label: 'Restore',
    ),
    NavigationDestination(
      icon: Icon(Icons.folder_open_rounded, size: 20),
      label: 'Browse',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_rounded, size: 20),
      label: 'Settings',
    ),
  ];

  static const _railDestinations = <NavigationRailDestination>[
    NavigationRailDestination(
      icon: Icon(Icons.dashboard_rounded, size: 20),
      label: Text('Home'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.backup_rounded, size: 20),
      label: Text('Backup'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.restore_rounded, size: 20),
      label: Text('Restore'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.folder_open_rounded, size: 20),
      label: Text('Browse'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.settings_rounded, size: 20),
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
