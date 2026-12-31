import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/activity/application/activity_jobs.dart';
import '../../features/activity/application/inline_jobs.dart';
import '../../features/activity/presentation/activity_widgets.dart';
import '../../features/dashboard/application/repository_browser_controller.dart';
import '../../features/dashboard/presentation/activity_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/files/application/transfer_activity.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/snapshot_browser/presentation/files_screen.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import 'app_destination.dart';
import 'app_icons.dart';
import 'quiet_ui.dart';
import 'tone/halftone_painter.dart';
import 'tone/tone_toast.dart' show ToneToastScope;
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
    required bool reduced,
    required bool wide,
    required double pillBottom,
    required double listBottom,
  }) {
    final showList = _activityOpen && jobs.isNotEmpty;
    // The pill grows into the list and back: one panel, animated by position
    // and by its own size and fade.
    final panel = AnimatedSwitcher(
      duration: AppMotion.slow,
      reverseDuration: AppMotion.standard,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.bottomCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) =>
          _activityPanelTransition(child, animation, reduced: reduced),
      child: jobs.isEmpty
          ? const SizedBox.shrink(key: ValueKey<String>('activity-none'))
          : showList
          ? ActivityListPanel(
              key: activityListKey,
              jobs: jobs,
              onOpenActivity: _openActivity,
            )
          : ActivityPill(
              key: activityPillKey,
              jobs: jobs,
              onTap: _openActivityList,
            ),
    );
    return Positioned.fill(
      child: Focus(
        focusNode: _activityListFocus,
        onKeyEvent: (node, event) {
          if (showList &&
              event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _closeActivityList();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            if (showList)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeActivityList,
                ),
              ),
            AnimatedPositioned(
              duration: reduced ? Duration.zero : AppMotion.slow,
              curve: AppMotion.standardCurve,
              left: wide ? null : (showList ? 16 : 24),
              right: wide ? 62 : (showList ? 16 : 24),
              bottom: showList ? listBottom : pillBottom,
              width: wide ? 358 : null,
              child: panel,
            ),
          ],
        ),
      ),
    );
  }

  /// Pill: slides up and fades in over 240 ms, fades out over 160 ms. List:
  /// grows up from the pill's edge with a fade.
  static Widget _activityPanelTransition(
    Widget child,
    Animation<double> animation, {
    required bool reduced,
  }) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.standardCurve,
      reverseCurve: AppMotion.standardCurve,
    );
    // Reduced motion: the pill and the list only fade.
    if (reduced) return FadeTransition(opacity: curved, child: child);
    if (child.key == activityListKey) {
      return FadeTransition(
        opacity: curved,
        child: SizeTransition(
          sizeFactor: curved,
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      );
    }
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.3),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(threeTabIndexProvider);
    final allJobs = ref.watch(activityJobsProvider);
    final transferJobs = ref.watch(transferActivityJobsProvider);
    final inlineJobIds = ref.watch(inlineActivityJobIdsProvider);
    final jobs = [
      for (final job in [...allJobs, ...transferJobs])
        if (!inlineJobIds.contains(job.id)) job,
    ];
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final reduced = MediaQuery.disableAnimationsOf(context);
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

        // A sheet or dialog pushed on the root navigator covers the tab
        // navigators without changing their own route's isCurrent. Watching
        // the shell's root route tells the screens they are covered.
        final rootRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        final tabs = widget.debugTabs;
        final roots = <Widget>[
          tabs?[0] ?? const FilesScreen(),
          tabs?[1] ?? const DashboardScreen(embedded: true),
          tabs?[2] ?? const SettingsScreen(),
        ];
        final pages = <Widget>[
          for (var i = 0; i < tabNavigatorKeys.length; i++)
            InlineJobVisibility(
              visible: index == i && rootRouteCurrent,
              child: NavigatorPopHandler<void>(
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
            ),
        ];
        final body = _TabCrossFade(
          key: _shellBodyKey,
          index: index,
          tabs: pages,
        );

        final wide = MediaQuery.sizeOf(context).width >= 760;
        final safeBottom = MediaQuery.paddingOf(context).bottom;
        if (wide) {
          // A phone on its side has its camera beside the rail.
          final railWidth = 72 + MediaQuery.paddingOf(context).left;
          return ToneToastScope(
            tabBar: true,
            pillVisible: jobs.isNotEmpty,
            child: Stack(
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
                          padding: EdgeInsets.only(left: railWidth),
                          child: MediaQuery.removePadding(
                            context: context,
                            removeLeft: true,
                            child: body,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: railWidth,
                        child: _DesktopRail(
                          selected: index,
                          onSelected: onSelected,
                        ),
                      ),
                    ],
                  ),
                ),
                _activityLayer(
                  jobs,
                  reduced: reduced,
                  wide: true,
                  pillBottom: 34,
                  listBottom: 104,
                ),
              ],
            ),
          );
        }

        // Phone placement: the pill sits 10 px above the T6 tab bar and the
        // job list ends on the same line, above the tab bar's safe-area inset.
        // With the keyboard open the layer is hidden so it never covers the
        // focused field.
        final activityBottom = math.max(safeBottom, 12.0) + 74;
        // NavigatorPopHandler alone owns tab back handling; a second
        // PopScope here made one back press pop two pages.
        return ToneToastScope(
          tabBar: true,
          pillVisible: jobs.isNotEmpty && !keyboardOpen,
          child: Stack(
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
                  reduced: reduced,
                  wide: false,
                  pillBottom: activityBottom,
                  listBottom: activityBottom,
                ),
            ],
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
    final reduced = MediaQuery.disableAnimationsOf(context);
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
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // The floor glides between the three equal tab cells.
                  final cell = constraints.maxWidth / 3;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: reduced ? Duration.zero : AppMotion.slow,
                        curve: AppMotion.standardCurve,
                        left: cell * selected + (cell - 110) / 2,
                        bottom: 0,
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
                      Row(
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
                                              textScaler:
                                                  MediaQuery.textScalerOf(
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
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One tab or rail glyph: the 22 px Lucide glyph, with the dot spot under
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
    final reduced = MediaQuery.disableAnimationsOf(context);
    final mono = context.mono;
    final accent = ToneRole.device.accent(Theme.of(context).brightness);
    // The rail: 72 px with a hairline inner edge. The active icon gets the dot spot
    // dot spot under it and a sideways T6 dot field rising from the rail's
    // inner edge beside it.
    return Container(
      decoration: BoxDecoration(
        color: mono.canvas,
        border: Border(right: BorderSide(color: mono.line)),
      ),
      // The ink of focus and hover is painted above the rail's colour.
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          right: false,
          child: Stack(
            children: [
              // The T6 dot field sits under the icons and glides to the active
              // tab's row (240 ms, calm curve, no spring).
              AnimatedPositioned(
                duration: reduced ? Duration.zero : AppMotion.slow,
                curve: AppMotion.standardCurve,
                left: 0,
                top: 15 + 66.0 * selected,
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
              Column(
                children: [
                  // rail: the design draws no mark above the tabs; the title bar
                  // owns the wordmark. First icon centre sits 63 px below it.
                  const SizedBox(height: 30),
                  for (var i = 0; i < 3; i++)
                    SizedBox(
                      width: 72,
                      height: 66,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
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
                                        color: selected == i
                                            ? mono.ink
                                            : mono.muted,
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
            ],
          ),
        ),
      ),
    );
  }
}

/// Cross-fades the tab content over 160 ms when the selected tab changes: the
/// outgoing tab fades out while the new one fades in. Every tab stays mounted
/// in its slot, so each tab keeps its scroll and route; only the two tabs in
/// the fade are painted and hit-tested.
class _TabCrossFade extends StatefulWidget {
  const _TabCrossFade({super.key, required this.index, required this.tabs});

  final int index;

  /// One entry per tab, in tab order. The order never changes, so each
  /// navigator keeps its element across switches.
  final List<Widget> tabs;

  @override
  State<_TabCrossFade> createState() => _TabCrossFadeState();
}

class _TabCrossFadeState extends State<_TabCrossFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: 1,
  );

  /// The tab that was showing before the latest switch.
  int? _outgoing;

  @override
  void didUpdateWidget(covariant _TabCrossFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _outgoing = oldWidget.index;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = AppMotion.standardCurve.transform(_controller.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.tabs.length; i++) _tabSlot(i, t),
          ],
        );
      },
    );
  }

  Widget _tabSlot(int i, double t) {
    final double opacity;
    if (i == widget.index) {
      opacity = t;
    } else if (i == _outgoing) {
      opacity = 1 - t;
    } else {
      opacity = 0;
    }
    return Positioned.fill(
      child: Offstage(
        offstage: opacity == 0,
        // A hidden tab takes no keyboard focus and runs no animations.
        child: TickerMode(
          enabled: opacity != 0,
          child: ExcludeFocus(
            excluding: i != widget.index,
            child: Opacity(
              opacity: opacity,
              child: IgnorePointer(
                ignoring: i != widget.index,
                child: widget.tabs[i],
              ),
            ),
          ),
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
