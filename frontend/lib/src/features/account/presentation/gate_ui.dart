import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Shared gate layout and form primitives for the first-run and account
/// screens (S-01…S-06, S-09, S-13, S-36…S-38).
///
/// Phone: a 24 px gutter column with an optional wordmark/back row, an
/// optional H3 art beside the title, and the form below.
/// Desktop (≥ 760 px): H3 art in the left column and the title plus form in a
/// 560 px right column.

/// Breakpoint at which gate screens switch to the two-column desktop layout.
const double toneGateBreakpoint = 760;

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
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final bool wordmark;

  /// H3 subject drawn in the left column on desktop.
  final ToneIllustrationSubject? art;

  /// H3 subject drawn beside the title block on phones.
  final ToneIllustrationSubject? headerArt;
  final double headerArtWidth;

  /// Phone title size; the design uses 28 on the S-13 plan header.
  final double titleSize;

  /// Desktop title size (30 in the gate boards).
  final double desktopTitleSize;

  /// Maximum phone content width (the design column is 342 px on a 390 px
  /// phone, so the 24 px gutter supplies the rest).
  final double maxPhoneWidth;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= toneGateBreakpoint;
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
                child: child,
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
                child: child,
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
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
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
                        const Align(
                          alignment: Alignment.topLeft,
                          child: QuietWordmark(),
                        ),
                      if (onBack != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: QuietBackRow(onBack: onBack!),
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
        final available = math.max(0.0, constraints.maxHeight - 64);
        // Where the centred content column starts, so the wordmark can sit at
        // the window's top-left corner rather than on the art block.
        final contentLeft = 40.0 + math.max(0.0, (width - 80 - maxContent) / 2);

        // No IntrinsicHeight here: the form may contain its own LayoutBuilder
        // (the Welcome doors), which cannot report intrinsic dimensions. The
        // block centres itself in the viewport instead and scrolls when tall.
        return Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: available),
                child: Center(
                  child: SizedBox(
                    width: maxContent,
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
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (onBack != null)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: QuietBackRow(onBack: onBack!),
                                ),
                              if (onBack != null) const SizedBox(height: 4),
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
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (wordmark)
              Positioned(
                left: contentLeft,
                top: 32,
                child: const QuietWordmark(),
              ),
          ],
        );
      },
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
          Text(subtitle!, style: context.toneBody.copyWith(fontSize: 14)),
        ],
      ],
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
