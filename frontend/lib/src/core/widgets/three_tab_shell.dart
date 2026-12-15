import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../features/activity/application/activity_jobs.dart';
import '../../features/activity/presentation/activity_widgets.dart';
import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/dashboard/presentation/activity_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/snapshot_browser/presentation/files_screen.dart';
import '../theme/app_theme.dart';
import 'app_destination.dart';
import 'app_icons.dart';
import 'quiet_ui.dart';
import 'tone/halftone_painter.dart';
import 'tone/tone_tokens.dart';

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
class ThreeTabShell extends ConsumerStatefulWidget {
  const ThreeTabShell({super.key, @visibleForTesting this.debugTabs});

  /// Test seam: replaces the Files, Backup-root and Settings pages.
  final List<Widget>? debugTabs;

  @override
  ConsumerState<ThreeTabShell> createState() => _ThreeTabShellState();
}

class _ThreeTabShellState extends ConsumerState<ThreeTabShell> {
  bool _activityOpen = false;
  final FocusNode _activityListFocus = FocusNode(debugLabel: 'ActivityList');

  @override
  void dispose() {
    _activityListFocus.dispose();
    super.dispose();
  }

  void _openActivityList() {
    setState(() => _activityOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _activityOpen) _activityListFocus.requestFocus();
    });
  }

  void _closeActivityList() {
    if (!_activityOpen) return;
    setState(() => _activityOpen = false);
    _activityListFocus.unfocus();
  }

  void _openActivity() {
    setState(() => _activityOpen = false);
    ref.read(threeTabIndexProvider).value = 1;
    final repository = ref.read(selectedRepositoryProvider).asData?.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      backupNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      backupNavigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ActivityScreen(repository: repository),
        ),
      );
    });
  }

  Widget _activityLayer(
    List<ActivityJob> jobs, {
    required bool wide,
    required double pillBottom,
    required double listBottom,
  }) {
    if (jobs.isEmpty) return const SizedBox.shrink();
    if (_activityOpen) {
      return Positioned.fill(
        child: Focus(
          focusNode: _activityListFocus,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              _closeActivityList();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeActivityList,
                ),
              ),
              Positioned(
                left: wide ? null : 16,
                right: wide ? 62 : 16,
                bottom: listBottom,
                width: wide ? 358 : null,
                child: ActivityListPanel(
                  key: activityListKey,
                  jobs: jobs,
                  onOpenActivity: _openActivity,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Positioned(
      left: wide ? null : 24,
      right: wide ? 62 : 24,
      bottom: pillBottom,
      width: wide ? 358 : null,
      child: ActivityPill(
        key: activityPillKey,
        jobs: jobs,
        onTap: _openActivityList,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(threeTabIndexProvider);
    final jobs = ref.watch(activityJobsProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (jobs.isEmpty || keyboardOpen) _activityOpen = false;
    return ValueListenableBuilder<int>(
      valueListenable: selected,
      builder: (context, index, _) {
        void onSelected(int next) {
          // Re-tapping the active tab returns its stack to the root.
          if (next == index) {
            tabNavigatorKeys[next].currentState?.popUntil((r) => r.isFirst);
          }
          if (_activityOpen) setState(() => _activityOpen = false);
          selected.value = next;
        }

        final tabs = widget.debugTabs;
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

        final wide = MediaQuery.sizeOf(context).width >= 760;
        final safeBottom = MediaQuery.paddingOf(context).bottom;
        if (wide) {
          return Stack(
            children: [
              Scaffold(
                backgroundColor: context.quietCanvas,
                // Paint the tab body first and the rail on top of it in a Stack:
                // the nested Navigator's route barrier blocks semantics of earlier
                // siblings, so a Row with the rail first hid the rail from screen
                // readers.
                body: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 72),
                        child: body,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: _DesktopRail(
                        selected: index,
                        onSelected: onSelected,
                      ),
                    ),
                  ],
                ),
              ),
              _activityLayer(jobs, wide: true, pillBottom: 34, listBottom: 104),
            ],
          );
        }

        // Phone placement: the pill sits 10 px above the T6 tab bar and the
        // N1+ list ends on the same line, above the tab bar's safe-area inset.
        // With the keyboard open the layer is hidden so it never covers the
        // focused field.
        final activityBottom = safeBottom + 86;
        // NavigatorPopHandler alone owns tab back handling; a second
        // PopScope here made one back press pop two pages.
        return Stack(
          children: [
            Scaffold(
              backgroundColor: context.quietCanvas,
              extendBody: true,
              body: body,
              bottomNavigationBar: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _GlassBar(selected: index, onSelected: onSelected),
              ),
            ),
            if (!keyboardOpen)
              _activityLayer(
                jobs,
                wide: false,
                pillBottom: activityBottom,
                listBottom: activityBottom,
              ),
          ],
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
    final mono = context.mono;
    final accent = ToneRole.device.accent(Theme.of(context).brightness);
    // T6: a floating bar in the tab fill over a 30 px blur, hairline edge and
    // the floating-surface shadow. The active tab gets a halftone floor under
    // it instead of a capsule.
    return Container(
      decoration: BoxDecoration(
        color: mono.tab,
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: mono.line),
        boxShadow: context.toneFloatShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Material(
            type: MaterialType.transparency,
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
                          borderRadius: BorderRadius.circular(32),
                          onTap: () => onSelected(i),
                          child: SizedBox(
                            height: 64,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                if (selected == i)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    height: 40,
                                    child: Center(
                                      child: SizedBox(
                                        width: 110,
                                        height: 40,
                                        child: IgnorePointer(
                                          child: CustomPaint(
                                            painter: HalftonePainter(
                                              kind: HalftoneKind.tabFloor,
                                              color: accent,
                                              opacity: 0.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  top: 2,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    child: _TabGlyph(
                                      name: _icons[i],
                                      active: selected == i,
                                      accent: accent,
                                      ink: mono.ink,
                                      muted: mono.muted,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 37,
                                  left: 0,
                                  right: 0,
                                  child: ExcludeSemantics(
                                    child: Text(
                                      _labels[i],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      // The 64 px bar fits up to 1.3x text;
                                      // the full label stays in Semantics.
                                      textScaler: MediaQuery.textScalerOf(
                                        context,
                                      ).clamp(maxScaleFactor: 1.3),
                                      style: TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 12.5,
                                        height: 16 / 12.5,
                                        fontWeight: selected == i
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        color: selected == i
                                            ? mono.ink
                                            : mono.muted,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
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
      ),
    );
  }
}

/// One tab or rail glyph: the 22 px Lucide glyph, with the I3 dot spot under
/// it when active.
class _TabGlyph extends StatelessWidget {
  const _TabGlyph({
    required this.name,
    required this.active,
    required this.accent,
    required this.ink,
    required this.muted,
  });

  final String name;
  final bool active;
  final Color accent;
  final Color ink;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (active)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: HalftonePainter(
                    kind: HalftoneKind.iconSpot,
                    color: accent,
                    opacity: 0.95,
                    radius: 22,
                  ),
                ),
              ),
            ),
          QuietGlyph(name, size: 22, color: active ? ink : muted),
        ],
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
    final mono = context.mono;
    final accent = ToneRole.device.accent(Theme.of(context).brightness);
    // RL1: 72 px rail with a hairline inner edge. The active icon gets the I3
    // dot spot under it and a sideways T6 dot field rising from the rail's
    // inner edge beside it.
    return Container(
      width: 72,
      decoration: BoxDecoration(
        color: mono.canvas,
        border: Border(right: BorderSide(color: mono.line)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 12),
            ExcludeSemantics(
              child: SvgPicture.asset(
                'assets/brand/syncter-logo.svg',
                width: 18,
                height: 18,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < 3; i++)
              SizedBox(
                width: 72,
                height: 66,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    if (selected == i)
                      Positioned(
                        left: 0,
                        top: -15,
                        width: 72,
                        height: 96,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: HalftonePainter(
                              kind: HalftoneKind.railMarker,
                              color: accent,
                              opacity: 0.5,
                            ),
                          ),
                        ),
                      ),
                    Semantics(
                      container: true,
                      button: true,
                      selected: selected == i,
                      label: _labels[i],
                      onTap: () => onSelected(i),
                      excludeSemantics: true,
                      child: Tooltip(
                        message: _labels[i],
                        excludeFromSemantics: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => onSelected(i),
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (selected == i)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        painter: HalftonePainter(
                                          kind: HalftoneKind.iconSpot,
                                          color: accent,
                                          opacity: 0.95,
                                          radius: 22,
                                        ),
                                      ),
                                    ),
                                  ),
                                QuietGlyph(
                                  _icons[i],
                                  size: 22,
                                  color: selected == i ? mono.ink : mono.muted,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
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
