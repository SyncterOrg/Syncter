import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../app_icons.dart';
import 'tone_button.dart';
import 'tone_link.dart';
import 'tone_tokens.dart';

/// Key of the phone bottom sheet's content container (tests and E2E).
const toneSheetKey = ValueKey<String>('tone.sheet');

/// Key of the desktop side panel's content container.
const toneSidePanelKey = ValueKey<String>('tone.side-panel');

/// Width at which sheets become right-hand side panels — the same breakpoint
/// the tab shell uses for its desktop rail.
const double toneSheetBreakpoint = 760;

/// Width of the desktop side panel.
const double toneSidePanelWidth = 440;

/// Opens a Screen tone sheet.
///
/// Below [toneSheetBreakpoint] it is a modal bottom sheet (28 px top radius,
/// grabber, light scrim); at or above it, a 440 px panel on the window's right
/// edge under a scrim. Sheets only collect input or review a choice before
/// data changes — a plain "are you sure?" is an undo toast instead.
///
/// [showClose] draws the phone title-row `Close` link used by the provider and
/// backup-location sheets; desktop panels always draw X.
Future<T?> showToneSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool showClose = false,
}) {
  // Phone sheets draw a title-row Close link; desktop panels
  // already draw the X in _ToneSheetHeader.
  final mono = context.mono;
  final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;

  // Reduced motion: every move becomes a fade.
  final reduced = MediaQuery.disableAnimationsOf(context);
  if (wide) {
    // The panel slides in from the trailing edge over 240 ms and leaves in
    // 160 ms. The scrim is painted here, not by the route barrier, so it can
    // fade over 160 ms while the panel is still moving.
    return Navigator.of(context, rootNavigator: true).push<T>(
      _ToneSidePanelRoute<T>(
        barrierDismissible: barrierDismissible,
        barrierLabel: MaterialLocalizations.of(context)
            .modalBarrierDismissLabel,
        transitionBuilder: (sheetContext, animation, _, child) =>
            _ToneSheetScrim(
              animation: animation,
              color: mono.scrim,
              child: reduced
                  ? FadeTransition(
                      opacity: CurvedAnimation(
                        parent: animation,
                        curve: AppMotion.standardCurve,
                        reverseCurve: AppMotion.standardCurve,
                      ),
                      child: child,
                    )
                  : SlideTransition(
                      position:
                          Tween<Offset>(
                            begin: const Offset(1, 0),
                            end: Offset.zero,
                          ).animate(
                            CurvedAnimation(
                              parent: animation,
                              curve: AppMotion.standardCurve,
                              reverseCurve: AppMotion.standardCurve,
                            ),
                          ),
                      child: child,
                    ),
            ),
        pageBuilder: (sheetContext, _, _) => Dialog(
          insetPadding: EdgeInsets.zero,
          alignment: Alignment.centerRight,
          backgroundColor: mono.sheet,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          child: Container(
            key: toneSidePanelKey,
            width: toneSidePanelWidth,
            decoration: BoxDecoration(
              color: mono.sheet,
              boxShadow: sheetContext.toneFloatShadow,
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: mono.line),
            ),
            // The ink of focus and hover is painted above the panel's colour.
            child: Material(
              type: MaterialType.transparency,
              // Clear of a tablet's status bar and a sideways phone's camera.
              child: SafeArea(
                left: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ToneSheetHeader(
                      title: title,
                      subtitle: subtitle,
                      onClose: () => Navigator.of(sheetContext).pop(),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          32,
                          subtitle == null ? 26 : 20,
                          32,
                          32,
                        ),
                        child: builder(sheetContext),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // The sheet and its scrim cover the floating tab bar, as the design draws it.
  final navigator = Navigator.of(context, rootNavigator: true);
  final localizations = MaterialLocalizations.of(context);
  return navigator.push<T>(
    _ToneSheetRoute<T>(
      sheetAnimationStyle: reduced ? AnimationStyle.noAnimation : null,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(
        localizations.bottomSheetLabel,
      ),
      modalBarrierColor: mono.scrim,
      isDismissible: barrierDismissible,
      enableDrag: barrierDismissible,
      builder: (sheetContext) => _ToneSheetFade(
        enabled: reduced,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: Container(
            key: toneSheetKey,
            decoration: BoxDecoration(
              color: mono.sheet,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(ToneRadius.sheet),
              ),
              boxShadow: sheetContext.toneFloatShadow,
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: mono.line),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(ToneRadius.sheet),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Grabber(),
                  _ToneSheetHeader(
                    title: title,
                    subtitle: subtitle,
                    showClose: showClose,
                    onClose: () => Navigator.of(sheetContext).pop(),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        subtitle == null ? 18 : 16,
                        24,
                        16,
                      ),
                      child: builder(sheetContext),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Desktop side panel route: the panel slides in over 240 ms and leaves in
/// 160 ms. The barrier is transparent because [_ToneSheetScrim] paints the
/// scrim.
class _ToneSidePanelRoute<T> extends RawDialogRoute<T> {
  _ToneSidePanelRoute({
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.transitionBuilder,
    required super.pageBuilder,
  }) : super(
         barrierColor: Colors.transparent,
         transitionDuration: AppMotion.slow,
       );

  @override
  Duration get reverseTransitionDuration => AppMotion.standard;
}

/// Phone sheet route: 240 ms slide up, 160 ms dismissal. Its barrier reaches
/// full scrim within the first 160 ms of the enter, so the scrim fades faster
/// than the sheet arrives.
class _ToneSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _ToneSheetRoute({
    required super.builder,
    required super.capturedThemes,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    required super.modalBarrierColor,
    required super.isDismissible,
    required super.enableDrag,
    AnimationStyle? sheetAnimationStyle,
  }) : super(
         isScrollControlled: true,
         useSafeArea: true,
         backgroundColor: Colors.transparent,
         elevation: 0,
         sheetAnimationStyle:
             sheetAnimationStyle ??
             AnimationStyle(
               duration: AppMotion.slow,
               reverseDuration: AppMotion.standard,
               curve: AppMotion.standardCurve,
               reverseCurve: AppMotion.standardCurve,
             ),
       );

  @override
  Curve get barrierCurve => Interval(
    0,
    AppMotion.standard.inMilliseconds / AppMotion.slow.inMilliseconds,
    curve: AppMotion.standardCurve,
  );
}

/// Reduced motion: the sheet content fades in over 160 ms instead of sliding.
class _ToneSheetFade extends StatefulWidget {
  const _ToneSheetFade({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<_ToneSheetFade> createState() => _ToneSheetFadeState();
}

class _ToneSheetFadeState extends State<_ToneSheetFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: widget.enabled ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _controller,
        curve: AppMotion.standardCurve,
      ),
      child: widget.child,
    );
  }
}

/// Fades the scrim behind a desktop panel in over 160 ms of its 240 ms enter.
class _ToneSheetScrim extends StatelessWidget {
  const _ToneSheetScrim({
    required this.animation,
    required this.color,
    required this.child,
  });

  final Animation<double> animation;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fade = CurvedAnimation(
      parent: animation,
      curve: Interval(
        0,
        AppMotion.standard.inMilliseconds / AppMotion.slow.inMilliseconds,
        curve: AppMotion.standardCurve,
      ),
      reverseCurve: AppMotion.standardCurve,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: FadeTransition(
            opacity: fade,
            child: ColoredBox(color: color),
          ),
        ),
        child,
      ],
    );
  }
}

/// One summary line of a review sheet.
@immutable
class ToneReviewRow {
  const ToneReviewRow(this.label, this.value, {this.chevron = false});

  /// Left-hand label, 15 / 600.
  final String label;

  /// Right-hand value, 13 muted.
  final String value;

  /// Draw a chevron after the value instead of ending the row.
  final bool chevron;
}

/// Opens a review sheet: what will change, then commit or cancel.
///
/// Resolves `true` when the commit button is pressed and `false` when the
/// sheet is cancelled or dismissed. Run the change after the call:
///
/// ```dart
/// if (await showReviewSheet(context, title: 'Recover this backup?',
///     rows: [...], commitLabel: 'Recover files')) {
///   await controller.recover();
/// }
/// ```
Future<bool> showReviewSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<ToneReviewRow> rows,
  required String commitLabel,
  String cancelLabel = 'Not now',
  String? commitIcon,
  ToneRole role = ToneRole.device,
  bool danger = false,
  bool barrierDismissible = true,
  double rowHeight = 44,
}) async {
  final result = await showToneSheet<bool>(
    context,
    title: title,
    subtitle: subtitle,
    barrierDismissible: barrierDismissible,
    builder: (sheetContext) => _ReviewBody(
      rows: rows,
      commitLabel: commitLabel,
      cancelLabel: cancelLabel,
      commitIcon: commitIcon,
      role: role,
      danger: danger,
      rowHeight: rowHeight,
    ),
  );
  return result ?? false;
}

class _ReviewBody extends StatelessWidget {
  const _ReviewBody({
    required this.rows,
    required this.commitLabel,
    required this.cancelLabel,
    required this.commitIcon,
    required this.role,
    required this.danger,
    required this.rowHeight,
  });

  final List<ToneReviewRow> rows;
  final String commitLabel;
  final String cancelLabel;
  final String? commitIcon;
  final ToneRole role;
  final bool danger;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final radius = BorderRadius.circular(ToneRadius.card);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: mono.surface, borderRadius: radius),
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: mono.line),
            borderRadius: radius,
          ),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++)
                Stack(
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: rowHeight),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: (rowHeight - 20) / 2 < 0
                              ? 0
                              : (rowHeight - 20) / 2,
                        ),
                        child: Row(
                          children: [
                            Text(
                              rows[i].label,
                              style: context.toneRowTitle.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              rows[i].value,
                              style: context.toneBody.copyWith(
                                fontSize: 13,
                                height: 18 / 13,
                              ),
                            ),
                            if (rows[i].chevron) ...[
                              const SizedBox(width: 6),
                              QuietGlyph(
                                'chevron-right',
                                size: 16,
                                color: mono.faint,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (i > 0)
                      Positioned(
                        top: 0,
                        left: 16,
                        right: 0,
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: mono.line,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ToneButton(
          label: commitLabel,
          icon: commitIcon,
          role: role,
          kind: danger ? ToneButtonKind.danger : ToneButtonKind.primary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: cancelLabel,
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    // The sheet column stretches its children, so the pill needs its own
    // centring: stretched, it paints as a full-width bar instead of a handle.
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Container(
          width: 36,
          height: 5,
          decoration: BoxDecoration(
            color: context.mono.faint,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      ),
    );
  }
}

class _ToneSheetHeader extends StatelessWidget {
  const _ToneSheetHeader({
    this.title,
    this.subtitle,
    this.onClose,
    this.showClose = false,
  });

  final String? title;
  final String? subtitle;

  /// Desktop panels close with an X; phone sheets rely on the scrim unless
  /// [showClose] draws the title-row Close action.
  final VoidCallback? onClose;
  final bool showClose;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;

    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Padding(
            padding: EdgeInsets.only(
              left: wide ? 32 : 24,
              right: wide ? 64 : 24,
              top: wide ? 24 : 19,
            ),
            child: Text(
              title!,
              style: wide ? context.toneCardTitle : context.toneSheetTitle,
            ),
          ),
        if (subtitle != null)
          Padding(
            padding: EdgeInsets.only(
              left: wide ? 32 : 24,
              right: wide ? 32 : 24,
              top: wide ? 10 : 6,
            ),
            child: Text(subtitle!, style: context.toneBody),
          ),
      ],
    );

    if (onClose == null) return heading;
    if (!wide) {
      if (!showClose) return heading;
      return SizedBox(
        width: double.infinity,
        child: Stack(
          children: [
            heading,
            Positioned(
              right: 20,
              top: 17,
              child: ToneLink(
                label: 'Close',
                onTap: onClose,
                color: mono.muted,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              ),
            ),
          ],
        ),
      );
    }

    // Full width, so the close button sits at the panel's right edge rather
    // than next to a short title.
    return SizedBox(
      width: double.infinity,
      child: Stack(
        children: [
          heading,
          Positioned(
            right: 12,
            top: 11,
            child: IconButton(
              onPressed: onClose,
              icon: QuietGlyph('x', size: 18, color: mono.muted),
              tooltip: 'Close',
            ),
          ),
        ],
      ),
    );
  }
}
