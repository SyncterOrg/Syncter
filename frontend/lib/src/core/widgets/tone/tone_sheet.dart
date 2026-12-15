import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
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
/// [showClose] draws the phone title-row `Close` link used by the D-44 and
/// D-45 provider and backup-location sheets; desktop panels always draw X.
Future<T?> showToneSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool showClose = false,
}) {
  // Phone D-44/D-45 sheets draw a title-row Close link; desktop panels
  // already draw the X in _ToneSheetHeader.
  final mono = context.mono;
  final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;

  if (wide) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: mono.scrim,
      builder: (sheetContext) => Dialog(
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
            border: Border.all(color: mono.line),
            boxShadow: sheetContext.toneFloatShadow,
          ),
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
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    // The sheet and its scrim cover the floating tab bar, as the design draws it.
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: barrierDismissible,
    enableDrag: barrierDismissible,
    barrierColor: mono.scrim,
    backgroundColor: Colors.transparent,
    elevation: 0,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: Container(
        key: toneSheetKey,
        decoration: BoxDecoration(
          color: mono.sheet,
          border: Border.all(color: mono.line),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(ToneRadius.sheet),
          ),
          boxShadow: sheetContext.toneFloatShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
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
                  24,
                ),
                child: builder(sheetContext),
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
  });

  final List<ToneReviewRow> rows;
  final String commitLabel;
  final String cancelLabel;
  final String? commitIcon;
  final ToneRole role;
  final bool danger;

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
          decoration: BoxDecoration(
            color: mono.surface,
            border: Border.all(color: mono.line),
            borderRadius: radius,
          ),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Divider(height: 1, thickness: 1, color: mono.line),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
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
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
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
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        width: 36,
        height: 5,
        decoration: BoxDecoration(
          color: context.mono.faint,
          borderRadius: BorderRadius.circular(3),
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
  /// [showClose] draws the D-44/D-45 title-row Close action.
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
