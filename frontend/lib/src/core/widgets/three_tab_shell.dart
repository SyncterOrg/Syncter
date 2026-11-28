import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/snapshot_browser/presentation/files_screen.dart';
import 'app_destination.dart';
import 'app_icons.dart';
import 'quiet_ui.dart';

/// Shared tab selection, also used by the command palette.
final backupNavigatorKey = GlobalKey<NavigatorState>();
final filesNavigatorKey = GlobalKey<NavigatorState>();
final settingsNavigatorKey = GlobalKey<NavigatorState>();

/// Index-aligned with the shell tabs: Files, Backup, Settings.
final tabNavigatorKeys = [
  filesNavigatorKey,
  backupNavigatorKey,
  settingsNavigatorKey,
];

/// Keeps the tab body alive as it moves between the wide and narrow layouts.
final _shellBodyKey = GlobalKey(debugLabel: 'ThreeTabShell.body');

/// Ends a pushed flow (sign-in, reconnect) on the shell. Pops back to the
/// shell when one is already mounted, so two shells never share
/// [backupNavigatorKey]; otherwise (first run) replaces the route with one.
void returnToThreeTabShell(NavigatorState navigator) {
  if (backupNavigatorKey.currentState != null) {
    navigator.popUntil((route) => route.isFirst);
    return;
  }
  navigator.pushReplacement(
    MaterialPageRoute<void>(builder: (_) => const ThreeTabShell()),
  );
}

/// The shell tab each palette/shortcut destination lives on.
int threeTabIndexFor(AppDestination destination) => switch (destination) {
  AppDestination.browse => 0,
  AppDestination.dashboard ||
  AppDestination.backup ||
  AppDestination.restore => 1,
  AppDestination.settings => 2,
};

final threeTabIndexProvider = Provider<ValueNotifier<int>>((ref) {
  final notifier = ValueNotifier<int>(0);
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// The three destinations that remain after the Files-first simplification.
class ThreeTabShell extends ConsumerWidget {
  const ThreeTabShell({super.key, @visibleForTesting this.debugTabs});

  /// Test seam: replaces the Files, Backup-root and Settings pages.
  final List<Widget>? debugTabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(threeTabIndexProvider);
    return ValueListenableBuilder<int>(
      valueListenable: selected,
      builder: (context, index, _) {
        void onSelected(int next) {
          // Re-tapping the active tab returns its stack to the root.
          if (next == index) {
            tabNavigatorKeys[next].currentState?.popUntil((r) => r.isFirst);
          }
          selected.value = next;
        }

        final tabs = debugTabs;
        final roots = <Widget>[
          tabs?[0] ?? const FilesScreen(),
          tabs?[1] ?? const DashboardScreen(embedded: true),
          tabs?[2] ?? const SettingsScreen(rootTab: true),
        ];
        final pages = <Widget>[
          for (var i = 0; i < tabNavigatorKeys.length; i++)
            NavigatorPopHandler<void>(
              enabled: index == i,
              onPopWithResult: (_) {
                // NavigatorPopHandler still fires for inactive tabs; only the
                // visible stack may consume a back press.
                if (index == i) tabNavigatorKeys[i].currentState?.maybePop();
              },
              child: _TabStack(
                navigatorKey: tabNavigatorKeys[i],
                root: roots[i],
              ),
            ),
        ];
        final body = IndexedStack(
          key: _shellBodyKey,
          index: index,
          children: pages,
        );

        if (MediaQuery.sizeOf(context).width >= 760) {
          return Scaffold(
            backgroundColor: context.quietCanvas,
            body: Row(
              children: [
                _DesktopRail(selected: index, onSelected: onSelected),
                Expanded(child: body),
              ],
            ),
          );
        }

        // NavigatorPopHandler alone owns tab back handling; a second
        // PopScope here made one back press pop two pages.
        return Scaffold(
          backgroundColor: context.quietCanvas,
          extendBody: true,
          body: body,
          bottomNavigationBar: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _GlassBar(selected: index, onSelected: onSelected),
          ),
        );
      },
    );
  }
}

class _GlassBar extends StatelessWidget {
  const _GlassBar({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static const _icons = ['folder-open', 'hard-drive-upload', 'settings'];
  static const _labels = ['Files', 'Backup', 'Settings'];

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    // Frosted N-1F glass from theme tokens, so light and dark both read.
    return ClipRRect(
      borderRadius: BorderRadius.circular(33),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Material(
          color: context.quietCanvas.withValues(alpha: 0.72),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(33),
            side: BorderSide(color: context.quietHair),
          ),
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                for (var i = 0; i < 3; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: selected == i,
                      label: _labels[i],
                      child: InkWell(
                        borderRadius: BorderRadius.circular(26),
                        onTap: () => onSelected(i),
                        child: Center(
                          child: AnimatedContainer(
                            duration: animate
                                ? const Duration(milliseconds: 160)
                                : Duration.zero,
                            curve: Curves.easeOutCubic,
                            width: 64,
                            height: 52,
                            decoration: BoxDecoration(
                              color: selected == i
                                  ? context.quietInk.withValues(alpha: 0.08)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(26),
                              border: selected == i
                                  ? Border.all(color: context.quietHair)
                                  : null,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                QuietGlyph(
                                  _icons[i],
                                  size: 19,
                                  color: selected == i
                                      ? context.quietInk
                                      : context.quietMuted,
                                ),
                                const SizedBox(height: 3),
                                ExcludeSemantics(
                                  child: Text(
                                    _labels[i],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    // The 52 px capsule fits up to 1.3x text;
                                    // the full label stays in Semantics.
                                    textScaler: MediaQuery.textScalerOf(context)
                                        .clamp(maxScaleFactor: 1.3),
                                    style: context.quietHint.copyWith(
                                      fontWeight: FontWeight.w500,
                                      color: selected == i
                                          ? context.quietInk
                                          : context.quietMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopRail extends StatelessWidget {
  const _DesktopRail({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static const _icons = ['folder-open', 'hard-drive-upload', 'settings'];
  static const _labels = ['Files', 'Backup', 'Settings'];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 60,
      decoration: BoxDecoration(
        color: context.quietCanvas,
        border: Border(right: BorderSide(color: context.quietHair)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 14),
            ExcludeSemantics(
              child: SvgPicture.asset(
                'assets/brand/syncter-logo.svg',
                width: 18,
                height: 18,
              ),
            ),
            const SizedBox(height: 20),
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Semantics(
                  button: true,
                  selected: selected == i,
                  label: _labels[i],
                  child: Tooltip(
                    message: _labels[i],
                    excludeFromSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => onSelected(i),
                      child: Container(
                        width: 44,
                        height: 36,
                        // Without alignment the tight box stretches the SVG.
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected == i
                              ? context.quietInk.withValues(alpha: 0.08)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: QuietGlyph(
                          _icons[i],
                          size: 18,
                          color: selected == i
                              ? context.quietInk
                              : context.quietMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabStack extends StatelessWidget {
  const _TabStack({required this.navigatorKey, required this.root});

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget root;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'tab-home'),
        builder: (_) => root,
      ),
    );
  }
}
