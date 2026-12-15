import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_icon.dart';
import 'tone_progress.dart';
import 'tone_sheet.dart' show toneSheetBreakpoint;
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
                        Semantics(
                          container: true,
                          button: true,
                          enabled: onAction != null,
                          label: actionLabel,
                          onTap: onAction,
                          excludeSemantics: true,
                          child: InkWell(
                            onTap: onAction,
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                              child: Text(
                                actionLabel!.toUpperCase(),
                                style: context.toneButtonLabel.copyWith(
                                  fontSize: 11,
                                  color: ToneRole.device.accent(brightness),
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
                    left: 11,
                    right: 11,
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
/// says otherwise. Toasts stack newest first at most three deep.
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
  );
}

/// Shows the A3 undo toast: the caller has already applied the change, and
/// the toast offers [duration] (5 s by default) to take it back.
///
/// * [onCommit] runs when the toast expires, is pushed out by a fourth newer
///   toast, or leaves the tree for any other reason. A confirmed action is
///   never silently dropped, so if the widget tree goes away before expiry
///   the commit still happens.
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
  required VoidCallback onCommit,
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
  _ToneToastOverlay.instance.show(context, job);
  return job.closed.future;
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
  final VoidCallback? onCommit;
  final VoidCallback? onUndo;

  /// True once the outcome is decided (committed or undone), so a later
  /// dispose cannot commit a second time.
  bool resolved = false;

  final Completer<void> closed = Completer<void>();
}

/// Owns the single overlay entry that holds every toast.
class _ToneToastOverlay {
  _ToneToastOverlay._();

  static final _ToneToastOverlay instance = _ToneToastOverlay._();

  /// Oldest first; the newest toast is rendered at the top of the stack.
  final List<_ToneToastJob> jobs = <_ToneToastJob>[];

  OverlayEntry? _entry;

  static const int maxVisible = 3;

  void show(BuildContext context, _ToneToastJob job) {
    _prune();
    if (_entry == null) {
      final overlay = Overlay.of(context, rootOverlay: true);
      _entry = OverlayEntry(builder: _build);
      overlay.insert(_entry!);
    }
    jobs.add(job);
    // Pushing out the oldest toast commits it: it was a confirmed action and
    // the user no longer has a way to undo it.
    while (jobs.length > maxVisible) {
      _resolve(jobs.removeAt(0), commit: true);
    }
    _entry?.markNeedsBuild();
  }

  /// Decides the job's outcome exactly once, then completes its future.
  void _resolve(_ToneToastJob job, {required bool commit}) {
    if (job.resolved) return;
    job.resolved = true;
    try {
      if (commit) {
        job.onCommit?.call();
      } else {
        job.onUndo?.call();
      }
    } finally {
      if (!job.closed.isCompleted) job.closed.complete();
    }
  }

  /// Expiry or Undo from a mounted toast view.
  void _finish(_ToneToastJob job, {required bool commit}) {
    _resolve(job, commit: commit);
    if (jobs.remove(job)) _refresh();
  }

  /// Called from the toast view's dispose when the tree is torn down before
  /// the countdown ends. The user's action was already confirmed, so commit
  /// it rather than silently dropping it; only mutate the overlay list later
  /// in [_prune], never during dispose.
  void _commitOnDispose(_ToneToastJob job) {
    _resolve(job, commit: true);
  }

  void _refresh() {
    if (jobs.isEmpty) {
      final entry = _entry;
      _entry = null;
      entry?.remove();
    } else {
      _entry?.markNeedsBuild();
    }
  }

  /// Drops resolved leftovers and a dead overlay entry before the next show.
  void _prune() {
    if (_entry != null && !_entry!.mounted) _entry = null;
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
    if (visible.isEmpty) return const SizedBox.shrink();
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= toneSheetBreakpoint;
          final bottom = wide
              ? 24.0
              : MediaQuery.paddingOf(context).bottom + 84;
          final toastWidth = wide ? 390.0 : (width - 32).clamp(0.0, width);
          // Newest first so it sits at the top of the stack; max three are
          // kept by [show].
          final ordered = visible.reversed.toList();
          return Padding(
            padding: EdgeInsets.only(
              left: wide ? 0 : 16,
              // Desktop: left edge starts at x = width − 420 (390 wide, 30 in).
              right: wide ? 30 : 16,
              bottom: bottom,
            ),
            child: Align(
              alignment: wide ? Alignment.bottomRight : Alignment.bottomCenter,
              child: SizedBox(
                width: toastWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < ordered.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _ToneToastView(
                        job: ordered[i],
                        key: ValueKey(ordered[i]),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ToneToastView extends StatefulWidget {
  const _ToneToastView({super.key, required this.job});

  final _ToneToastJob job;

  @override
  State<_ToneToastView> createState() => _ToneToastViewState();
}

class _ToneToastViewState extends State<_ToneToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.job.duration,
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onStatus);
    _controller.forward();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _ToneToastOverlay.instance._finish(widget.job, commit: true);
    }
  }

  /// Undo: the action is rolled back, so never commit.
  void _undo() {
    _ToneToastOverlay.instance._finish(widget.job, commit: false);
  }

  @override
  void dispose() {
    // The tree went away (route popped, app closed, toast pushed out by a
    // newer one) before the window elapsed: a confirmed user action must not
    // be dropped, so commit it now unless Undo or expiry already decided.
    _ToneToastOverlay.instance._commitOnDispose(widget.job);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => ToneToast(
        message: job.message,
        sub: job.sub,
        role: job.role,
        icon: job.icon,
        actionLabel: job.actionLabel,
        onAction: job.actionLabel == null ? null : _undo,
        countdown: job.onCommit == null ? null : 1 - _controller.value,
      ),
    );
  }
}
