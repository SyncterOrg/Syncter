import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';
import 'app_icons.dart';

/// Shared quiet UI primitives. Every screen composes these instead of AppBars,
/// cards and ad-hoc typography. See DESIGN.md for the rules.
extension QuietTheme on BuildContext {
  // The quiet ink steps map one-to-one onto the Screen tone tokens (60 / 55 /
  // 38% ink over the canvas is the design's muted / subtle / faint).
  Color get quietInk => mono.ink;
  Color get quietMuted => mono.muted;
  Color get quietFaint => mono.faint;

  /// Text tier for hints and section labels: 55% ink passes WCAG AA (4.5:1) in both themes.
  Color get quietSubtle => mono.subtle;
  Color get quietHair => mono.line;
  Color get quietCanvas => mono.canvas;

  TextStyle get quietDisplay => TextStyle(
    fontFamily: 'Inter',
    fontSize: 30,
    height: 1.16,
    fontWeight: FontWeight.w600,
    letterSpacing: -1.2,
    color: quietInk,
  );

  TextStyle get quietTitle => TextStyle(
    fontFamily: 'Inter',
    fontSize: 16.5,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.35,
    color: quietInk,
  );

  TextStyle get quietTitleSm => TextStyle(
    fontFamily: 'Inter',
    fontSize: 15,
    height: 1.2,
    fontWeight: FontWeight.w600,
    color: quietInk,
  );

  TextStyle get quietBody => TextStyle(
    fontFamily: 'Inter',
    fontSize: 15,
    height: 1.45,
    fontWeight: FontWeight.w400,
    color: quietMuted,
  );

  TextStyle get quietBodySm => TextStyle(
    fontFamily: 'Inter',
    fontSize: 13,
    height: 1.45,
    fontWeight: FontWeight.w400,
    color: quietMuted,
  );

  TextStyle get quietLabel => TextStyle(
    fontFamily: 'Inter',
    fontSize: 12.5,
    height: 1.3,
    fontWeight: FontWeight.w500,
    color: quietMuted,
  );

  TextStyle get quietHint => TextStyle(
    fontFamily: 'Inter',
    fontSize: 11.5,
    height: 1.35,
    fontWeight: FontWeight.w400,
    color: quietSubtle,
  );

  TextStyle get quietLinkStyle => TextStyle(
    fontFamily: 'Inter',
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: quietInk.withValues(alpha: 0.78),
  );
}

/// Canvas, safe area, centred column and optional scrolling.
class QuietPage extends StatelessWidget {
  const QuietPage({
    super.key,
    required this.child,
    this.maxWidth = 560,
    this.vertical = 40,
    this.scrollable = true,
    this.bottom,
  });

  final Widget child;
  final double maxWidth;
  final double vertical;
  final bool scrollable;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.quietCanvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // On desktop the content column starts at a fixed 48 px from the
            // body's left edge (the 72 px desktop rail puts it at window x =
            // 120, as every desktop design draws it). Phones keep the compact
            // centred column.
            final desktop = MediaQuery.sizeOf(context).width >= 760;
            Widget content = Padding(
              padding: desktop
                  ? EdgeInsets.symmetric(vertical: vertical)
                  : const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: child,
            );

            if (scrollable) {
              content = SingleChildScrollView(child: content);
            }

            final column = ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                children: [
                  Expanded(child: content),
                  if (bottom != null) bottom!,
                ],
              ),
            );
            if (!desktop) return Center(child: column);
            return Padding(
              padding: const EdgeInsets.only(left: 48, right: 24),
              child: Align(alignment: Alignment.topLeft, child: column),
            );
          },
        ),
      ),
    );
  }
}

class QuietBackRow extends StatelessWidget {
  const QuietBackRow({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    // 48 px target (WCAG 2.5.8); the faint 16 px glyph stays right-aligned.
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
            width: 48,
            height: 48,
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 2),
                child: QuietGlyph(
                  'arrow-left',
                  size: 16,
                  color: context.quietFaint,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One screen-reader button for a tappable row or card: title, subtitle and
/// trailing state are read together, and VoiceOver/TalkBack announce it as a
/// button (an InkWell alone reads as plain text).
Widget quietTappable({
  required VoidCallback? onTap,
  required Widget child,
  BorderRadius? borderRadius,
  bool? selected,
}) {
  return MergeSemantics(
    child: Semantics(
      button: true,
      enabled: onTap != null,
      selected: selected,
      inMutuallyExclusiveGroup: selected == null ? null : true,
      child: InkWell(onTap: onTap, borderRadius: borderRadius, child: child),
    ),
  );
}

class QuietWordmark extends StatelessWidget {
  const QuietWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          'assets/brand/syncter-logo.svg',
          width: 18,
          height: 18,
          colorFilter: ColorFilter.mode(context.quietInk, BlendMode.srcIn),
        ),
        const SizedBox(width: 9),
        Text(
          'SYNCTER',
          style: TextStyle(
            fontFamily: 'JetBrains Mono',
            fontSize: 10,
            letterSpacing: 2.4,
            fontWeight: FontWeight.w500,
            color: context.quietInk.withValues(alpha: 0.58),
          ),
        ),
      ],
    );
  }
}
