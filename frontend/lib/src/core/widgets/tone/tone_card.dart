import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import 'tone_section_header.dart';
import 'tone_tokens.dart';

/// Hairline card in the Screen tone surface language (16 px radius, surface
/// fill, 1 px line). Optionally tappable.
class ToneCard extends StatelessWidget {
  const ToneCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.semanticLabel,
    this.borderRadius = ToneRadius.card,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final double borderRadius;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final radius = BorderRadius.circular(borderRadius);
    Widget body = Padding(padding: padding, child: child);
    if (onTap != null) {
      body = InkWell(onTap: onTap, borderRadius: radius, child: body);
    }
    body = Container(
      clipBehavior: clipBehavior,
      decoration: BoxDecoration(color: mono.surface, borderRadius: radius),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: mono.line),
        borderRadius: radius,
      ),
      // The ink of focus and hover is painted above the card's colour.
      child: Material(type: MaterialType.transparency, child: body),
    );
    if (onTap == null && semanticLabel == null) return body;
    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticLabel,
      onTap: onTap,
      child: body,
    );
  }
}

/// A card of hairline-separated rows (`group` in the Screen tone design).
class ToneGroupCard extends StatelessWidget {
  const ToneGroupCard({
    super.key,
    required this.children,
    this.dividerIndent = 16,
    this.padding,
  });

  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final line = context.mono.line;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++)
          Stack(
            children: [
              children[i],
              if (i > 0)
                Positioned(
                  top: 0,
                  left: dividerIndent,
                  right: 0,
                  child: Divider(height: 1, thickness: 1, color: line),
                ),
            ],
          ),
      ],
    );
    return ToneCard(
      padding: padding ?? EdgeInsets.zero,
      child: ToneListFade(child: content),
    );
  }
}

/// Rows of a list arrive together: the whole list fades in once over 160 ms
/// when it first appears. Rows do not stagger.
class ToneListFade extends StatefulWidget {
  const ToneListFade({super.key, required this.child});

  final Widget child;

  @override
  State<ToneListFade> createState() => _ToneListFadeState();
}

class _ToneListFadeState extends State<ToneListFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(
      parent: _controller,
      curve: AppMotion.standardCurve,
    );
    // Semantics stay in the tree while the rows fade in.
    // Reduced motion shows the rows at once.
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: curve,
      builder: (context, child) => Opacity(
        opacity: still ? 1 : curve.value,
        alwaysIncludeSemantics: true,
        child: child,
      ),
      child: widget.child,
    );
  }
}

/// A hairline card of rows with an optional section caption above it.
class ToneGroup extends StatelessWidget {
  const ToneGroup({super.key, this.label, required this.children});

  final String? label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null) ToneSectionLabel(label!),
        ToneGroupCard(children: children),
      ],
    );
  }
}
