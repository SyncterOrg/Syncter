import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'app_icons.dart';

/// Shared quiet UI primitives. Every screen composes these instead of AppBars,
/// cards and ad-hoc typography. See DESIGN.md v3 for the rules.
extension QuietTheme on BuildContext {
  ColorScheme get _cs => Theme.of(this).colorScheme;

  Color get quietInk => _cs.onSurface;
  Color get quietMuted => _cs.onSurface.withValues(alpha: 0.60);
  Color get quietFaint => _cs.onSurface.withValues(alpha: 0.38);

  /// Text tier for hints and section labels: 55% ink passes WCAG AA (4.5:1) in both themes.
  Color get quietSubtle => _cs.onSurface.withValues(alpha: 0.55);
  Color get quietHair => _cs.onSurface.withValues(alpha: 0.09);
  Color get quietCanvas => _cs.surface;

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
    this.vertical = 56,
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
            // Real available width (the window minus the desktop rail): below
            // maxWidth + 48 the centred column would touch the edges, so keep
            // the compact gutter instead.
            final wide = constraints.maxWidth >= maxWidth + 48;
            Widget content = Padding(
              padding: EdgeInsets.symmetric(
                horizontal: wide ? 0 : 24,
                vertical: wide ? vertical : 32,
              ),
              child: child,
            );

            if (scrollable) {
              content = SingleChildScrollView(child: content);
            }

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Column(
                  children: [
                    Expanded(child: content),
                    if (bottom != null) bottom!,
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Back affordance, page title and at most one subtitle.
class QuietHeader extends StatelessWidget {
  const QuietHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.actions = const [],
    this.compactTitle = false,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final bool compactTitle;

  @override
  Widget build(BuildContext context) {
    final ink = context;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onBack != null) ...[
          Row(
            children: [
              const Spacer(),
              QuietBackRow(onBack: onBack!),
            ],
          ),
          const SizedBox(height: 36),
        ],
        Row(
          // Actions sit on the title's line, not centred against a
          // wrapped subtitle.
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: compactTitle
                          ? ink.quietDisplay.copyWith(fontSize: 26)
                          : ink.quietDisplay,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      subtitle!,
                      style: ink.quietBodySm.copyWith(fontSize: 14),
                    ),
                  ],
                ],
              ),
            ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
          ],
        ),
      ],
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

class QuietSectionLabel extends StatelessWidget {
  const QuietSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.quietLabel.copyWith(
          fontSize: 12,
          color: context.quietSubtle,
        ),
      ),
    ),
  );
}

/// Hairline-separated list row.
class QuietRow extends StatelessWidget {
  const QuietRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.borderTop = true,
    this.trailingChevron = true,
    this.selected,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool borderTop;
  final bool trailingChevron;

  /// Non-null for one option of a single-choice list.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final ink = context;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: borderTop
          ? BoxDecoration(
              border: Border(top: BorderSide(color: ink.quietHair)),
            )
          : null,
      child: Row(
        children: [
          if (leading != null) ...[
            SizedBox(width: 26, child: Center(child: leading)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: ink.quietTitle),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: ink.quietBodySm),
                ],
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (trailingChevron && onTap != null)
            QuietGlyph('chevron-right', size: 15, color: ink.quietFaint),
        ],
      ),
    );

    if (onTap == null) return row;
    return quietTappable(onTap: onTap, selected: selected, child: row);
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

/// First-run choice card: one decision, one action label, no meta.
class QuietDoor extends StatelessWidget {
  const QuietDoor({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.action,
    required this.onTap,
    this.enabled = true,
    this.unavailableReason,
  });

  final Widget icon;
  final String title;
  final String description;
  final String action;
  final VoidCallback? onTap;
  final bool enabled;
  final String? unavailableReason;

  @override
  Widget build(BuildContext context) {
    final ink = context;
    final effective = enabled ? onTap : null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: Colors.transparent,
        child: quietTappable(
          onTap: effective,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            constraints: const BoxConstraints(minHeight: 200),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              border: Border.all(color: ink.quietHair),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                icon,
                const SizedBox(height: 20),
                Text(title, style: ink.quietTitle.copyWith(fontSize: 18)),
                const SizedBox(height: 7),
                Text(
                  enabled ? description : (unavailableReason ?? description),
                  style: ink.quietBodySm,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (enabled) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Text(
                        action,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: ink.quietInk,
                        ),
                      ),
                      const SizedBox(width: 7),
                      QuietGlyph(
                        'arrow-right',
                        size: 14,
                        color: ink.quietMuted,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class QuietFieldLabel extends StatelessWidget {
  const QuietFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: context.quietLabel);
}

class QuietPrimaryButton extends StatelessWidget {
  const QuietPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 50,
      width: double.infinity,
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

class QuietLink extends StatelessWidget {
  const QuietLink({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(label, style: context.quietLinkStyle),
        ),
      ),
    );
  }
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

class QuietEmptyState extends StatelessWidget {
  const QuietEmptyState({
    super.key,
    required this.title,
    required this.body,
    this.action,
    this.icon,
  });

  final String title;
  final String body;
  final Widget? action;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final ink = context;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[icon!, const SizedBox(height: 24)],
          Text(title, style: ink.quietTitle.copyWith(fontSize: 18)),
          const SizedBox(height: 8),
          Text(body, style: ink.quietBodySm),
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );
  }
}
