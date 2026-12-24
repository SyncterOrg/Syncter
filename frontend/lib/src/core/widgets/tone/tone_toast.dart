import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../app_icons.dart';
import 'tone_icon.dart';
import 'tone_progress.dart';
import 'tone_sheet.dart' show toneSheetBreakpoint;
import 'tone_tap_target.dart';
import 'tone_tokens.dart';

/// What a toast is reporting. Each type picks a default role, glyph and
/// lifetime.
enum ToneToastType { success, info, warning, error }

ToneRole _roleFor(ToneToastType type) => switch (type) {
  ToneToastType.success => ToneRole.green,
  ToneToastType.info => ToneRole.device,
  ToneToastType.warning => ToneRole.amber,
  ToneToastType.error => ToneRole.rose,
};

String _iconFor(ToneToastType type) => switch (type) {
  ToneToastType.success => 'circle-check',
  ToneToastType.info => 'info',
  ToneToastType.warning => 'triangle-alert',
  ToneToastType.error => 'circle-alert',
};

Duration _durationFor(ToneToastType type) => switch (type) {
  ToneToastType.success || ToneToastType.info => const Duration(seconds: 4),
  ToneToastType.warning => const Duration(seconds: 5),
  ToneToastType.error => const Duration(seconds: 6),
};

typedef _ToastPlacement = ({bool tabBar, bool pillVisible});

/// Where the toast host sits: the shell's tab bar and whether the job pill is
/// currently drawn. Screens outside a shell (pushed full-screen flows) have
/// no scope, so their toasts sit 24 px above the bottom.
///
/// The scope feeds the overlay live, so a pill that appears or disappears
/// while a toast is showing moves the toast instead of letting them overlap.
class ToneToastScope extends StatefulWidget {
  const ToneToastScope({
    super.key,
    required this.tabBar,
    required this.pillVisible,
    required this.child,
  });

  final bool tabBar;
  final bool pillVisible;
  final Widget child;

  @override
  State<ToneToastScope> createState() => _ToneToastScopeState();
}

class _ToneToastScopeState extends State<ToneToastScope> {
  late final ValueNotifier<_ToastPlacement> _placement = ValueNotifier((
    tabBar: widget.tabBar,
    pillVisible: widget.pillVisible,
  ));

  @override
  void didUpdateWidget(covariant ToneToastScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _placement.value = (tabBar: widget.tabBar, pillVisible: widget.pillVisible);
  }

  @override
  void dispose() {
    _placement.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ToneToastScopeData(placement: _placement, child: widget.child);
}

class _ToneToastScopeData extends InheritedWidget {
  const _ToneToastScopeData({required this.placement, required super.child});

  final ValueListenable<_ToastPlacement> placement;

  @override
  bool updateShouldNotify(_ToneToastScopeData oldWidget) =>
      placement != oldWidget.placement;
}

ValueListenable<_ToastPlacement>? _placementSourceOf(BuildContext context) =>
    context.getInheritedWidgetOfExactType<_ToneToastScopeData>()?.placement;

/// One floating toast (design `toast`): a blurred floating surface with a
/// role tile, a title, an optional second line and an optional action.
///
/// Its width is set by the parent (the overlay uses 358 px on a 390 px phone
/// and 390 px on desktop). [type] chooses the default role and glyph; [role]
/// and [icon] override them for job events and undo toasts.
class ToneToast extends StatelessWidget {
  const ToneToast({
    super.key,
    required this.message,
    this.sub,
    this.type = ToneToastType.info,
    this.role,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.onClose,
    this.countdown,
  });

  /// First line, 14 / 600.
  final String message;

  /// Optional second line, 11.5 muted.
  final String? sub;

  /// Semantic kind: success, info, warning or error.
  final ToneToastType type;

  /// Role tile gradient; defaults to the one for [type].
  final ToneRole? role;

  /// Glyph in the leading tile, from `assets/icons/ui/`; defaults to the one
  /// for [type].
  final String? icon;

  /// Optional right-hand action (the `Undo` in an undo toast).
  final String? actionLabel;

  /// Fires when [actionLabel] is tapped.
  final VoidCallback? onAction;

  /// Shows a close button. For a toast that stays until it is dismissed.
  final VoidCallback? onClose;

  /// Remaining time as 0..1; draws the thin rose countdown along the bottom.
  final double? countdown;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final tileRole = role ?? _roleFor(type);
    final tileIcon = icon ?? _iconFor(type);
    final radius = BorderRadius.circular(18);
    final mergedLabel = sub == null ? message : '$message. $sub';

    return Semantics(
      container: true,
      onDismiss: onClose,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: mono.tab,
          border: Border.all(color: mono.line),
          borderRadius: radius,
          boxShadow: context.toneFloatShadow,
        ),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: sub == null ? 5 : 11,
                    horizontal: 11,
                  ),
                  child: Row(
                    children: [
                      ToneTile(icon: tileIcon, role: tileRole, size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Semantics(
                          container: true,
                          label: mergedLabel,
                          liveRegion: true,
                          excludeSemantics: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                message,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 14,
                                  height: 20 / 14,
                                  fontWeight: FontWeight.w600,
                                  color: mono.ink,
                                ),
                              ),
                              if (sub != null)
                                Text(
                                  sub!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.toneCaption.copyWith(
                                    fontSize: 11.5,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (actionLabel != null) ...[
                        const SizedBox(width: 8),
                        ToneTapTarget(
                          minSize: 44,
                          layoutHeight: 20,
                          child: Semantics(
                            container: true,
                            button: true,
                            enabled: onAction != null,
                            label: actionLabel,
                            onTap: onAction,
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: onAction,
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                height: 20,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    const SizedBox(width: 8),
                                    Text(
                                      actionLabel!.toUpperCase(),
                                      style: context.toneButtonLabel.copyWith(
                                        fontSize: 11,
                                        color: ToneRole.device.accent(
                                          brightness,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (onClose != null) ...[
                        const SizedBox(width: 8),
                        ToneTapTarget(
                          minSize: 44,
                          layoutHeight: 20,
                          child: Semantics(
                            container: true,
                            button: true,
                            label: 'Close',
                            onTap: onClose,
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: onClose,
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 28,
                                height: 20,
                                child: Center(
                                  child: QuietGlyph(
                                    'x',
                                    size: 16,
                                    color: mono.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (countdown != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 1,
                    child: ExcludeSemantics(
                      child: ToneProgressBar(
                        value: countdown!.clamp(0.0, 1.0),
                        role: ToneRole.rose,
                        height: 2,
                        duration: Duration.zero,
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

/// Shows a transient toast (no commit behaviour).
///
/// Success and info stay for 4 s, warning 5 s, error 6 s unless [duration]
/// says otherwise. A newer toast replaces the one showing.
void showToneToast(
  BuildContext context, {
  required String message,
  String? sub,
  ToneToastType type = ToneToastType.info,
  ToneRole? role,
  String? icon,
  Duration? duration,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  assert(
    (actionLabel == null) == (onAction == null),
    'actionLabel and onAction go together',
  );
  _ToneToastOverlay.instance.show(
    context,
    _ToneToastJob(
      message: message,
      sub: sub,
      role: role ?? _roleFor(type),
      icon: icon ?? _iconFor(type),
      duration: duration ?? _durationFor(type),
      actionLabel: actionLabel,
      // Tapping the action resolves the toast the same way Undo does: the
      // callback runs once and the toast closes. There is nothing to commit.
      onUndo: onAction,
    ),
    placement: _placementSourceOf(context),
  );
}

/// Shows the undo toast: the caller has already applied the change, and
/// the toast offers [duration] (5 s by default) to take it back.
///
/// With assistive navigation the toast stays until it is answered or closed.
///
/// * [onCommit] runs when the toast expires, is closed, is replaced by a newer toast,
///   leaves the tree for any other reason, or when the app goes to the
///   background or quits. A confirmed action is never silently dropped.
///   Return the action's future, so quitting can wait for it.
/// * [onUndo] runs instead of the commit when the user taps Undo; the toast
///   then closes without committing.
///
/// The returned future completes when the toast closes, after commit or undo.
///
/// ```dart
/// final removed = controller.removeNow(); // the UI acts at once
/// showUndoToast(
///   context,
///   message: 'Backup deleted',
///   sub: 'Old laptop · 12 versions',
///   onCommit: () => unawaited(api.delete(removed.id)),
///   onUndo: () => controller.restore(removed),
/// );
/// ```
Future<void> showUndoToast(
  BuildContext context, {
  required String message,
  String? sub,
  required FutureOr<void> Function() onCommit,
  VoidCallback? onUndo,
  Duration duration = const Duration(seconds: 5),
  ToneRole role = ToneRole.rose,
  String icon = 'circle-alert',
}) {
  final job = _ToneToastJob(
    message: message,
    sub: sub,
    role: role,
    icon: icon,
    duration: duration,
    actionLabel: 'Undo',
    onCommit: onCommit,
    onUndo: onUndo,
  );
  _ToneToastOverlay.instance.show(
    context,
    job,
    placement: _placementSourceOf(context),
  );
  return job.closed.future;
}

/// Runs every action that still waits behind an undo toast and completes when
/// they are done, or after [timeout]. For quitting: the process ends next.
Future<void> commitWaitingToasts({
  Duration timeout = const Duration(seconds: 5),
}) async {
  final overlay = _ToneToastOverlay.instance..commitWaiting();
  await Future.wait(overlay.running.toList())
      .timeout(timeout, onTimeout: () => const []);
}

/// One toast's state, shared between the overlay and its view.
class _ToneToastJob {
  _ToneToastJob({
    required this.message,
    required this.sub,
    required this.role,
    required this.icon,
    required this.duration,
    this.actionLabel,
    this.onCommit,
    this.onUndo,
  });

  final String message;
  final String? sub;
  final ToneRole role;
  final String icon;
  final Duration duration;
  final String? actionLabel;
  final FutureOr<void> Function()? onCommit;
  final VoidCallback? onUndo;

  /// True once the outcome is decided (committed or undone), so a later
  /// dispose cannot commit a second time.
  bool resolved = false;

  final Completer<void> closed = Completer<void>();
}

/// Owns the single overlay entry that holds every toast.
class _ToneToastOverlay with WidgetsBindingObserver {
  _ToneToastOverlay._();

  static final _ToneToastOverlay instance = _ToneToastOverlay._();

  /// Oldest first; only the newest toast is kept.
  final List<_ToneToastJob> jobs = <_ToneToastJob>[];

  /// The newest message that came while an undo toast shows. It takes its place then.
  (_ToneToastJob, ValueListenable<_ToastPlacement>?)? _next;

  /// Commits that have started and not finished yet.
  final Set<Future<void>> running = {};

  bool _observing = false;
  OverlayEntry? _entry;

  /// A toast that has left [jobs] and is fading out over 160 ms before the
  /// overlay entry is removed.
  _ToneToastJob? _leaving;

  /// Placement source of the scope the current toast belongs to, if any.
  ValueListenable<_ToastPlacement>? _placementSource;
  bool _tabBar = false;
  bool _pillVisible = false;

  void _attachPlacement(ValueListenable<_ToastPlacement>? source) {
    if (identical(_placementSource, source)) return;
    _placementSource?.removeListener(_onPlacementChanged);
    _placementSource = source;
    source?.addListener(_onPlacementChanged);
    final value = source?.value;
    _tabBar = value?.tabBar ?? false;
    _pillVisible = value?.pillVisible ?? false;
  }

  void _detachPlacement() {
    _placementSource?.removeListener(_onPlacementChanged);
    _placementSource = null;
    _tabBar = false;
    _pillVisible = false;
  }

  void _onPlacementChanged() {
    final source = _placementSource;
    if (source == null) return;
    final value = source.value;
    if (_tabBar == value.tabBar && _pillVisible == value.pillVisible) return;
    _tabBar = value.tabBar;
    _pillVisible = value.pillVisible;
    _scheduleToastBuild();
  }

  /// Rebuilds the overlay entry after a placement change. Placement updates
  /// arrive while the shell is building, so defer a rebuild that would land
  /// inside the build phase.
  void _scheduleToastBuild() {
    if (_entry == null) return;
    final phase = WidgetsBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _entry?.markNeedsBuild();
      });
    } else {
      _entry!.markNeedsBuild();
    }
  }

  void show(
    BuildContext context,
    _ToneToastJob job, {
    required ValueListenable<_ToastPlacement>? placement,
  }) {
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    _prune();
    if (_entry == null) {
      final overlay = Overlay.of(context, rootOverlay: true);
      _entry = OverlayEntry(builder: _build);
      overlay.insert(_entry!);
    }
    // A message the person may not have caused must not end their time to undo.
    if (job.onCommit == null && jobs.any((job) => job.onCommit != null)) {
      _dropNext();
      _next = (job, placement);
      return;
    }
    // Only the newest toast shows. A second undo toast commits the first: the user
    // has lost the way to take that action back.
    for (final existing in jobs) {
      _resolve(existing, commit: true);
    }
    _leaving = null;
    jobs
      ..clear()
      ..add(job);
    _attachPlacement(placement);
    _entry?.markNeedsBuild();
  }

  void _dropNext() {
    final next = _next;
    _next = null;
    if (next != null) _resolve(next.$1, commit: true);
  }

  /// Decides the job's outcome exactly once, then completes its future.
  void _resolve(_ToneToastJob job, {required bool commit}) {
    if (job.resolved) return;
    job.resolved = true;
    try {
      if (commit) {
        final work = job.onCommit?.call();
        if (work is Future<void>) _track(work);
      } else {
        job.onUndo?.call();
      }
    } finally {
      if (!job.closed.isCompleted) job.closed.complete();
    }
  }

  void _track(Future<void> work) {
    late final Future<void> tracked;
    tracked = () async {
      try {
        await work;
      } on Object catch (error) {
        // Callers report their own failures; this one did not.
        debugPrint('[ToneToast] commit failed: ${error.runtimeType}');
      }
    }().whenComplete(() => running.remove(tracked));
    running.add(tracked);
  }

  /// The countdown stands still while the app draws no frames, and a process
  /// that ends disposes nothing. So the waiting actions run now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        commitWaiting();
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        break;
    }
  }

  void commitWaiting() {
    for (final job in [...jobs]) {
      if (job.onCommit != null) _finish(job, commit: true);
    }
  }

  /// Expiry or Undo from a mounted toast view.
  void _finish(_ToneToastJob job, {required bool commit}) {
    _resolve(job, commit: commit);
    if (jobs.remove(job)) {
      final next = _next;
      _next = null;
      if (next == null) {
        _leaving = job;
      } else {
        jobs.add(next.$1);
        _attachPlacement(next.$2);
      }
      _refresh();
    }
  }

  /// The leaving toast has faded out: drop it and remove the entry if idle.
  void _exitDone(_ToneToastJob job) {
    if (_leaving != job) return;
    _leaving = null;
    _refresh();
  }

  /// Called from the toast view's dispose when the tree is torn down before
  /// the countdown ends. The user's action was already confirmed, so commit
  /// it rather than silently dropping it; only mutate the overlay list later
  /// in [_prune], never during dispose.
  void _commitOnDispose(_ToneToastJob job) {
    _resolve(job, commit: true);
  }

  void _refresh() {
    if (jobs.isEmpty && _leaving == null) {
      final entry = _entry;
      _entry = null;
      entry?.remove();
      _detachPlacement();
    } else {
      _entry?.markNeedsBuild();
    }
  }

  /// Drops resolved leftovers and a dead overlay entry before the next show.
  void _prune() {
    if (_entry != null && !_entry!.mounted) {
      _dropNext();
      _entry = null;
      _detachPlacement();
    }
    jobs.removeWhere((job) => job.resolved);
    if (jobs.isEmpty && _entry != null) {
      _entry?.markNeedsBuild();
    }
  }

  Widget _build(BuildContext context) {
    final visible = [
      for (final job in jobs)
        if (!job.resolved) job,
    ];
    final job = visible.isEmpty ? _leaving : visible.last;
    if (job == null) return const SizedBox.shrink();
    final tabBar = _tabBar;
    final pillVisible = _pillVisible;
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= toneSheetBreakpoint;
          final media = MediaQuery.of(context);
          final safeBottom = media.padding.bottom;
          final keyboard = media.viewInsets.bottom;
          final toastWidth = wide ? 390.0 : (width - 32).clamp(0.0, width);
          final toast = SizedBox(
            width: toastWidth,
            child: _ToneToastView(
              job: job,
              leaving: visible.isEmpty,
              key: ValueKey(job),
            ),
          );
          if (wide) {
            // Desktop: bottom-right; stacked 16 px above the job pill when it
            // shows, otherwise the desktop design slot y = height − 100.
            if (pillVisible) {
              return Padding(
                padding: const EdgeInsets.only(right: 30, bottom: 108),
                child: Align(alignment: Alignment.bottomRight, child: toast),
              );
            }
            return Padding(
              padding: EdgeInsets.only(
                right: 30,
                top: (constraints.maxHeight - 100).clamp(0.0, double.infinity),
              ),
              child: Align(alignment: Alignment.topRight, child: toast),
            );
          }
          // Phone: above the job pill when it shows, above the tab bar in the
          // shell, and 24 px above the bottom on screens without a tab bar.
          final barInset = math.max(safeBottom, 12.0);
          var bottom = !tabBar
              ? 24.0
              : pillVisible
              ? barInset + 148
              : safeBottom + 84;
          if (keyboard > 0) {
            // The keyboard covers the tab bar and pill; sit just above it.
            bottom = math.max(bottom, keyboard + (tabBar ? 84 : 24));
          }
          return Padding(
            padding: EdgeInsets.only(left: 16, right: 16, bottom: bottom),
            child: Align(alignment: Alignment.bottomCenter, child: toast),
          );
        },
      ),
    );
  }
}

class _ToneToastView extends StatefulWidget {
  const _ToneToastView({super.key, required this.job, this.leaving = false});

  final _ToneToastJob job;

  /// Set once the toast has been resolved: it fades out instead of counting.
  final bool leaving;

  @override
  State<_ToneToastView> createState() => _ToneToastViewState();
}

class _ToneToastViewState extends State<_ToneToastView>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.job.duration,
  );

  /// Slide up and fade in over 240 ms.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: AppMotion.slow,
  );

  /// Fade out over 160 ms once the toast leaves.
  late final AnimationController _exit = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.leaving) {
      // Resolved before its first frame: there is nothing to fade out.
      final job = widget.job;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ToneToastOverlay.instance._exitDone(job),
      );
      return;
    }
    _controller.addStatusListener(_onStatus);
    _enter.forward();
  }

  /// With a screen reader or a switch control nobody reaches Undo in five
  /// seconds: the toast then waits until it is answered or closed.
  bool _waits = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.leaving) return;
    _waits =
        widget.job.actionLabel != null &&
        MediaQuery.accessibleNavigationOf(context);
    if (_waits) {
      _controller.stop();
    } else if (!_controller.isCompleted) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _ToneToastView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.leaving && !oldWidget.leaving) {
      final job = widget.job;
      _exit.reverse().then((_) => _ToneToastOverlay.instance._exitDone(job));
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _ToneToastOverlay.instance._finish(widget.job, commit: true);
    }
  }

  void _close() {
    _ToneToastOverlay.instance._finish(widget.job, commit: true);
  }

  /// Undo: the action is rolled back, so never commit.
  void _undo() {
    _ToneToastOverlay.instance._finish(widget.job, commit: false);
  }

  @override
  void dispose() {
    // The tree went away (route popped, toast pushed out by a newer one)
    // before the window elapsed: a confirmed user action must not be dropped,
    // so commit it now unless Undo or expiry already decided.
    _ToneToastOverlay.instance._commitOnDispose(widget.job);
    _controller.dispose();
    _enter.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    // Reduced motion keeps the fades and drops the slide.
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_controller, _enter, _exit]),
      builder: (context, _) {
        final entered = AppMotion.standardCurve.transform(_enter.value);
        return Opacity(
          opacity: (entered * _exit.value).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, reduced ? 0 : (1 - entered) * 24),
            child: ToneToast(
              message: job.message,
              sub: job.sub,
              role: job.role,
              icon: job.icon,
              actionLabel: job.actionLabel,
              onAction: job.actionLabel == null || widget.leaving
                  ? null
                  : _undo,
              onClose: _waits && !widget.leaving ? _close : null,
              countdown: job.onCommit == null || _waits
                  ? null
                  : 1 - _controller.value,
            ),
          ),
        );
      },
    );
  }
}
