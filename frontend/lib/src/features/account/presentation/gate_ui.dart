import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/app_links.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../core/widgets/tone/halftone_painter.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Shared gate layout and form primitives for the first-run and account
/// screens.
///
/// Phone: a 24 px gutter column with an optional wordmark/back row, an
/// optional art beside the title, and the form below.
/// Desktop (≥ 1100 px): art in the left column and the title plus form in a
/// 560 px right column.

/// Breakpoint at which gate screens switch to the two-column desktop layout.
const double toneGateBreakpoint = toneTwoColumnBreakpoint;

class ToneGateScaffold extends StatelessWidget {
  const ToneGateScaffold({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.onBack,
    this.wordmark = false,
    this.art,
    this.headerArt,
    this.headerArtWidth = 96,
    this.titleSize = 30,
    this.desktopTitleSize = 30,
    this.maxPhoneWidth = 440,
    this.phoneTopPadding = 40,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final bool wordmark;

  /// illustration subject drawn in the left column on desktop.
  final ToneIllustrationSubject? art;

  /// illustration subject drawn beside the title block on phones.
  final ToneIllustrationSubject? headerArt;
  final double headerArtWidth;

  /// Phone title size; the design uses 28 on the plan header.
  final double titleSize;

  /// Desktop title size (30 in the gate designs).
  final double desktopTitleSize;

  /// Maximum phone content width (the design column is 342 px on a 390 px
  /// phone, so the 24 px gutter supplies the rest).
  final double maxPhoneWidth;

  /// Top inset of the phone gate column. The designs pull the later steps
  /// closer to the status bar than the default gate.
  final double phoneTopPadding;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= toneGateBreakpoint;
    // Typed text and focus stay when a fold or a resize changes the layout.
    final form = KeyedSubtree(key: GlobalObjectKey(context), child: child);
    return Scaffold(
      backgroundColor: context.mono.canvas,
      body: SafeArea(
        child: wide
            ? _DesktopGate(
                title: title,
                subtitle: subtitle,
                onBack: onBack,
                wordmark: wordmark,
                art: art,
                titleSize: desktopTitleSize,
                child: form,
              )
            : _PhoneGate(
                title: title,
                subtitle: subtitle,
                onBack: onBack,
                wordmark: wordmark,
                headerArt: headerArt,
                headerArtWidth: headerArtWidth,
                titleSize: titleSize,
                maxWidth: maxPhoneWidth,
                topPadding: phoneTopPadding,
                child: form,
              ),
      ),
    );
  }
}

/// Counts wrapped lines with the design's flow estimate (`_wrap` in the
/// design source's helper) so reserved text block heights match the designs.
int toneBoardWrapLines(String text, double width, double size) {
  final cpl = math.max(8, (width / (size * 0.54)).floor());
  var lines = 1;
  var current = 0;
  for (final word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final add = word.length + (current == 0 ? 0 : 1);
    if (current + add > cpl) {
      lines++;
      current = word.length;
    } else {
      current += add;
    }
  }
  return lines;
}

/// Gate wordmark: caps mono 10 / 400, muted, tracked 1.4, as the designs draw.
class ToneGateWordmark extends StatelessWidget {
  const ToneGateWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      'SYNCTER',
      style: TextStyle(
        fontFamily: 'JetBrains Mono',
        fontSize: 10,
        height: 14 / 10,
        fontWeight: FontWeight.w400,
        letterSpacing: 1.4,
        color: context.mono.muted,
      ),
    );
  }
}

/// Gate link row: 13.5 / 500 muted text, optional right-edge chevron and a
/// 30 px row block (text 20 + 10 below unless [bottomGap] says otherwise).
class ToneGateLink extends StatelessWidget {
  const ToneGateLink({
    super.key,
    required this.label,
    this.onTap,
    this.chevron = false,
    this.alignEnd = false,
    this.bottomGap = 10,
  });

  final String label;
  final VoidCallback? onTap;
  final bool chevron;
  final bool alignEnd;
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onTap != null;
    final text = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: alignEnd ? TextAlign.right : TextAlign.left,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13.5,
        height: 20 / 13.5,
        fontWeight: FontWeight.w500,
        color: enabled ? mono.muted : mono.faint,
      ),
    );
    final Widget row;
    if (chevron) {
      row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: text,
            ),
          ),
          SizedBox(
            width: 16,
            height: 20,
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: QuietGlyph('chevron-right', size: 15, color: mono.faint),
              ),
            ),
          ),
        ],
      );
    } else if (alignEnd) {
      row = Align(alignment: Alignment.topRight, child: text);
    } else {
      row = text;
    }
    return ToneTapTarget(
      minSize: 44,
      layoutHeight: 20 + bottomGap,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomGap),
            child: row,
          ),
        ),
      ),
    );
  }
}

/// "By creating an account you agree to …" under the sign-up button.
class TermsLine extends StatefulWidget {
  const TermsLine({super.key});

  @override
  State<TermsLine> createState() => _TermsLineState();
}

class _TermsLineState extends State<TermsLine> {
  final _terms = TapGestureRecognizer()
    ..onTap = () => AppLinks.open(AppLinks.terms);
  final _privacy = TapGestureRecognizer()
    ..onTap = () => AppLinks.open(AppLinks.privacyPolicy);

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = TextStyle(
      color: context.mono.ink,
      fontWeight: FontWeight.w500,
    );
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'By creating an account you agree to the '),
          TextSpan(text: 'Terms of use', style: link, recognizer: _terms),
          const TextSpan(text: ' and the '),
          TextSpan(text: 'Privacy policy', style: link, recognizer: _privacy),
          const TextSpan(text: '.'),
        ],
      ),
      style: context.toneBody.copyWith(fontSize: 12.5),
    );
  }
}

/// Gate back affordance: 18 px muted arrow, right-aligned in a 44 px target.
class ToneGateBackButton extends StatelessWidget {
  const ToneGateBackButton({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Back',
      onTap: onBack,
      excludeSemantics: true,
      child: Tooltip(
        message: 'Back',
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onBack,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Align(
              alignment: Alignment.centerRight,
              child: Transform.translate(
                offset: const Offset(2, 0),
                child: QuietGlyph(
                  'arrow-left',
                  size: 18,
                  color: context.mono.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhoneGate extends StatelessWidget {
  const _PhoneGate({
    required this.title,
    required this.subtitle,
    required this.onBack,
    required this.wordmark,
    required this.headerArt,
    required this.headerArtWidth,
    required this.titleSize,
    required this.maxWidth,
    required this.topPadding,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final bool wordmark;
  final ToneIllustrationSubject? headerArt;
  final double headerArtWidth;
  final double titleSize;
  final double maxWidth;
  final double topPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final hasTopRow = wordmark || onBack != null;
    return LayoutBuilder(
      builder: (context, constraints) => _buildColumn(
        context,
        mono,
        hasTopRow,
        // The 24 px gutter each side lives inside the scroll view.
        math.min(maxWidth, math.max(0.0, constraints.maxWidth - 48)),
      ),
    );
  }

  Widget _buildColumn(
    BuildContext context,
    MonoTokens mono,
    bool hasTopRow,
    double contentWidth,
  ) {
    // The art sits beside the title so the title wraps around it. The title
    // gets room for its longest word first: on a 320 px screen, or at a large
    // text scale, the art gives way instead of the title breaking mid-word.
    final scale = MediaQuery.textScalerOf(context).scale(titleSize) / titleSize;
    final artBudget = contentWidth - 14 - 214 * scale;
    final artWidth = headerArt == null
        ? 0.0
        : math.min(headerArtWidth, math.max(0.0, artBudget));
    final showArt = headerArt != null && artWidth >= 56;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, topPadding, 24, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasTopRow) ...[
                SizedBox(
                  height: 48,
                  child: Stack(
                    children: [
                      if (wordmark)
                        const Positioned(
                          left: 0,
                          top: 16,
                          child: ToneGateWordmark(),
                        ),
                      if (onBack != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Transform.translate(
                            offset: const Offset(0, -7),
                            child: ToneGateBackButton(onBack: onBack!),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ] else
                const SizedBox(height: 24),
              if (showArt)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _GateHeading(
                        title: title,
                        subtitle: subtitle,
                        titleSize: titleSize,
                        ink: mono.ink,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Transform.translate(
                      offset: const Offset(0, -6),
                      child: ToneIllustration(headerArt!, size: artWidth),
                    ),
                  ],
                )
              else
                _GateHeading(
                  title: title,
                  subtitle: subtitle,
                  titleSize: titleSize,
                  ink: mono.ink,
                ),
              SizedBox(height: subtitle == null ? 10 : 16),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopGate extends StatelessWidget {
  const _DesktopGate({
    required this.title,
    required this.subtitle,
    required this.onBack,
    required this.wordmark,
    required this.art,
    required this.titleSize,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final bool wordmark;
  final ToneIllustrationSubject? art;
  final double titleSize;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final maxContent = math.min(width - 80, 1200.0);
        final gap = maxContent >= 1200 ? 80.0 : 40.0;
        final rightWidth = math.min(560.0, (maxContent - gap) * 0.58);
        final leftWidth = maxContent - gap - rightWidth;
        final artSize = math.min(520.0, leftWidth);
        // Design coordinates are in window space, where the fixed title bar
        // occupies the top 45 px (desktop designs: wordmark y 140, block centred in
        // the 140–860 band). Subtract the title bar when the page is framed
        // by it, so the position matches the designs in the app and in tests
        // that render the gate on its own.
        final titleBar = math.max(
          0.0,
          MediaQuery.sizeOf(context).height - constraints.maxHeight,
        );
        final bandTop = math.max(0.0, 140.0 - titleBar);
        const bandHeight = 720.0;
        final bandBottom = math.max(
          0.0,
          constraints.maxHeight - bandTop - bandHeight,
        );
        final available = math.max(
          0.0,
          constraints.maxHeight - bandTop - bandBottom,
        );
        // The desktop designs place the left column at x 130 and the right column
        // at x 770 on a 1440 px window (a 1200 px content row, nudged 10 px
        // right of the window centre). Keep that offset at wider windows and
        // clamp the side margins on narrower ones.
        final contentLeft = math.max(40.0, (width - maxContent) / 2) + 10;
        final contentRight = math.max(0.0, width - contentLeft - maxContent);
        // Keeps the scrolling block clear of the wordmark when the content
        // is taller than the band; centring is unchanged for short blocks.
        final wordmarkReserve = wordmark ? 30.0 : 0.0;

        // No IntrinsicHeight here: the form may contain its own LayoutBuilder
        // (the Welcome doors), which cannot report intrinsic dimensions. The
        // block centres itself in the design's band and scrolls when tall. The
        // wordmark lives inside the scroll view so a short window scrolls it
        // with the content instead of letting the art pass underneath it.
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            contentLeft,
            bandTop,
            contentRight,
            bandBottom,
          ),
          child: Stack(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: available),
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: wordmarkReserve),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: leftWidth,
                          child: art == null
                              ? const SizedBox.shrink()
                              : Center(
                                  child: ToneIllustration(art!, size: artSize),
                                ),
                        ),
                        SizedBox(width: gap),
                        SizedBox(
                          width: rightWidth,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _GateHeading(
                                    title: title,
                                    subtitle: subtitle,
                                    titleSize: titleSize,
                                    ink: mono.ink,
                                  ),
                                  SizedBox(height: subtitle == null ? 10 : 16),
                                  child,
                                ],
                              ),
                              // The design draws the back arrow above the
                              // heading without adding height to the centred
                              // content block.
                              if (onBack != null)
                                Positioned(
                                  right: 0,
                                  top: -47,
                                  child: ToneGateBackButton(onBack: onBack!),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (wordmark)
                const Positioned(left: 0, top: 0, child: ToneGateWordmark()),
            ],
          ),
        );
      },
    );
  }
}

/// Secondary gate button at an exact design height.
///
/// [ToneButton] fixes its height at 50 px (40 compact), while the social
/// buttons are drawn at 44 px and the "Add a folder" button at 46 px. Same fill,
/// border, label, halo, focus ring and semantics as the secondary ToneButton.
class GateSecondaryButton extends StatelessWidget {
  const GateSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.brand,
    this.height = 44,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? icon;

  /// An official provider mark shown instead of the label. The label stays the
  /// accessible name.
  final Widget? brand;
  final double height;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(ToneRadius.control);
    final labelColor = enabled ? mono.ink : mono.faint;
    final labelText = Text(
      label.toUpperCase(),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.toneButtonLabel.copyWith(color: labelColor),
    );
    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          QuietGlyph(icon!, size: 16, color: labelColor),
          const SizedBox(width: 8),
        ],
        Flexible(child: labelText),
      ],
    );
    Widget body = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        canRequestFocus: false,
        borderRadius: radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          constraints: const BoxConstraints(minWidth: double.infinity),
          decoration: BoxDecoration(
            border: Border.all(color: mono.line),
            borderRadius: radius,
          ),
          child: Center(
            child: brand != null
                ? Opacity(opacity: enabled ? 1 : 0.4, child: brand)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: labelRow,
                  ),
          ),
        ),
      ),
    );
    if (enabled) {
      body = CustomPaint(
        painter: HalftonePainter(
          kind: HalftoneKind.buttonHalo,
          color: mono.faint,
          opacity: 0.7,
          clipRadius: ToneRadius.control,
          expand: 22,
          excludeCenter: true,
        ),
        child: body,
      );
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        shortcuts: enabled
            ? const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              }
            : null,
        actions: enabled
            ? <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    onPressed?.call();
                    return null;
                  },
                ),
              }
            : null,
        child: AppFocusRing(radius: ToneRadius.control, child: body),
      ),
    );
  }
}

class _GateHeading extends StatelessWidget {
  const _GateHeading({
    required this.title,
    required this.subtitle,
    required this.titleSize,
    required this.ink,
  });

  final String title;
  final String? subtitle;
  final double titleSize;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final subtitleLines = subtitle == null
            ? 0
            : toneBoardWrapLines(subtitle!, constraints.maxWidth, 14);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: titleSize,
                  height: 1.16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -1.2,
                  color: ink,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: subtitleLines * 20.0),
                child: Text(
                  subtitle!,
                  style: context.toneBody.copyWith(
                    fontSize: 14,
                    height: 20 / 14,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Dotted horizontal rule (the design's halftone `divider`).
class ToneDottedDivider extends StatelessWidget {
  const ToneDottedDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 4,
      width: double.infinity,
      child: CustomPaint(
        painter: _DottedRulePainter(
          color: context.mono.faint.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

class _DottedRulePainter extends CustomPainter {
  const _DottedRulePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final count = (size.width / 5).floor();
    for (var i = 0; i <= count; i++) {
      canvas.drawCircle(Offset(2 + i * 5, 2), 0.8, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DottedRulePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// What a page shows when it could not load: the reason and "Try again".
class ToneGateRetry extends StatelessWidget {
  const ToneGateRetry({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneErrorNote(message, size: 13),
        const SizedBox(height: 16),
        ToneButton(
          label: 'Try again',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: onRetry,
        ),
      ],
    );
  }
}
