import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_icon.dart';
import 'tone_progress.dart';
import 'tone_tokens.dart';

/// One list row (`list_row` in the design): title, subtitle, optional
/// leading tile/glyph, trailing widget or value, chevron and inline N2
/// progress.
class ToneListRow extends StatelessWidget {
  const ToneListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.minHeight = 64,
    this.height,
    this.padding,
    this.verticalPadding = 11,
    this.danger = false,
    this.showChevron,
    this.trailingChevron = true,
    this.progress,
    this.progressIndeterminate = false,
    this.progressRole = ToneRole.device,
    this.progressHeight = 4,
    this.selected = false,
    this.toggled,
    this.semanticLabel,
    this.titleStyle,
    this.titleWeight,
    this.titleColor,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 2,
    this.value,
    this.onValueTap,
    this.valueSemanticsLabel,
    this.trailingGap = 8,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double minHeight;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final double verticalPadding;
  final bool danger;
  final bool? showChevron;
  final bool trailingChevron;
  final double? progress;
  final bool progressIndeterminate;
  final ToneRole progressRole;
  final double progressHeight;
  final bool selected;
  final bool? toggled;
  final String? semanticLabel;
  final TextStyle? titleStyle;
  final FontWeight? titleWeight;
  final Color? titleColor;
  final int titleMaxLines;
  final int subtitleMaxLines;
  final String? value;
  final VoidCallback? onValueTap;
  final String? valueSemanticsLabel;
  final double trailingGap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final hasLeading = leading != null;
    final chevron =
        showChevron ??
        (onTap != null && trailing == null && value == null && trailingChevron);
    final resolvedTitleColor =
        titleColor ?? (danger ? ToneRole.rose.accent(brightness) : mono.ink);
    final resolvedTitleWeight =
        titleWeight ??
        (leading is ToneTile ? FontWeight.w600 : FontWeight.w500);
    final effectivePadding =
        padding ??
        EdgeInsets.fromLTRB(
          hasLeading ? 14 : 16,
          verticalPadding,
          16,
          verticalPadding,
        );

    final valueWidget = value == null
        ? null
        : onValueTap == null
        ? Text(
            value!,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              height: 18 / 13,
              color: mono.muted,
            ),
          )
        : Semantics(
            button: true,
            enabled: true,
            label: valueSemanticsLabel ?? value,
            onTap: onValueTap,
            excludeSemantics: true,
            child: InkWell(
              onTap: onValueTap,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Text(
                  value!,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    height: 18 / 13,
                    color: mono.muted,
                  ),
                ),
              ),
            ),
          );

    final row = Container(
      constraints: BoxConstraints(minHeight: height ?? minHeight),
      padding: effectivePadding,
      color: selected ? mono.raised : null,
      child: Row(
        crossAxisAlignment: subtitle != null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.center,
        children: [
          if (hasLeading) ...[
            SizedBox(width: 40, height: 40, child: Center(child: leading!)),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: titleMaxLines,
                  overflow: TextOverflow.ellipsis,
                  style:
                      titleStyle ??
                      context.toneRowTitle.copyWith(
                        fontWeight: resolvedTitleWeight,
                        color: resolvedTitleColor,
                      ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle!,
                    maxLines: subtitleMaxLines,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneBody.copyWith(
                      fontSize: 12.5,
                      height: 17 / 12.5,
                    ),
                  ),
                ],
                if (progress != null || progressIndeterminate) ...[
                  const SizedBox(height: 8),
                  ToneProgressBar(
                    value: progress ?? 0,
                    indeterminate: progressIndeterminate,
                    role: progressRole,
                    height: progressHeight,
                    backgroundColor: mono.surface,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            SizedBox(width: trailingGap == 8 ? 8 : trailingGap),
            trailing!,
          ] else if (valueWidget != null) ...[
            const SizedBox(width: 12),
            valueWidget,
          ],
          if (chevron) ...[
            const SizedBox(width: 8),
            QuietGlyph('chevron-right', size: 16, color: mono.faint),
          ],
        ],
      ),
    );

    if (onTap == null) {
      if (selected && semanticLabel != null) {
        return Semantics(
          container: true,
          selected: selected,
          toggled: toggled,
          label: semanticLabel,
          child: row,
        );
      }
      if (toggled != null) {
        return Semantics(container: true, toggled: toggled, child: row);
      }
      if (semanticLabel != null) {
        return Semantics(label: semanticLabel, child: row);
      }
      return row;
    }
    final content = InkWell(onTap: onTap, child: row);
    return Semantics(
      container: true,
      button: true,
      selected: selected ? true : null,
      toggled: toggled,
      label: semanticLabel,
      onTap: onTap,
      child: content,
    );
  }
}

/// A value row for sheets and review summaries (label left, value right).
class ToneValueRow extends StatelessWidget {
  const ToneValueRow({
    super.key,
    required this.label,
    required this.value,
    this.chevron = false,
    this.danger = false,
    this.minHeight = 52,
  });

  final String label;
  final String value;
  final bool chevron;
  final bool danger;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Text(
              label,
              style: context.toneRowTitle.copyWith(fontWeight: FontWeight.w500),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.toneBody.copyWith(
                  fontSize: 13,
                  height: 18 / 13,
                  color: danger ? mono.danger : mono.muted,
                ),
              ),
            ),
            if (chevron) ...[
              const SizedBox(width: 6),
              QuietGlyph('chevron-right', size: 16, color: mono.faint),
            ],
          ],
        ),
      ),
    );
  }
}

/// Bare I3 icon for a row: ink glyph over a role-coloured dot spot.
class ToneRowGlyph extends StatelessWidget {
  const ToneRowGlyph(
    this.name, {
    super.key,
    this.role = ToneRole.device,
    this.color,
    this.danger = false,
  });

  final String name;
  final ToneRole role;
  final Color? color;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final resolvedRole = danger ? ToneRole.rose : role;
    return SizedBox(
      width: 36,
      height: 36,
      child: Center(
        child: ToneIcon(
          name,
          size: 22,
          role: resolvedRole,
          color:
              color ??
              (danger
                  ? resolvedRole.accent(Theme.of(context).brightness)
                  : mono.ink),
        ),
      ),
    );
  }
}

/// Accent (or disabled faint) text action at the right edge of a group row.
class ToneRowAction extends StatelessWidget {
  const ToneRowAction({
    super.key,
    required this.label,
    this.onTap,
    this.muted = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final color = onTap == null
        ? mono.faint
        : muted
        ? mono.muted
        : ToneRole.device.accent(brightness);
    final text = Text(
      label,
      textAlign: TextAlign.right,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13.5,
        height: 18 / 13.5,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    );
    if (onTap == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: text,
      );
    }
    return Semantics(
      button: true,
      enabled: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: text,
        ),
      ),
    );
  }
}

/// Small right-hand chevron used by rows and choice lists.
class ToneRowChevron extends StatelessWidget {
  const ToneRowChevron({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) {
    return QuietGlyph('chevron-right', size: size, color: context.mono.faint);
  }
}

/// Check mark on the selected choice of a picker card.
class ToneRowCheck extends StatelessWidget {
  const ToneRowCheck({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) {
    return QuietGlyph('check', size: size, color: context.mono.ink);
  }
}

/// Single-choice row with a check on the selected option.
class ToneChoiceRow extends StatelessWidget {
  const ToneChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    this.onTap,
    this.description,
    this.height = 56,
  });

  final String title;
  final String? description;
  final bool selected;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: description == null ? title : '$title. $description',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: context.toneRowTitle.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (description != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          description!,
                          style: context.toneBody.copyWith(
                            fontSize: 12.5,
                            height: 17 / 12.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 12),
                  QuietGlyph('check', size: 16, color: mono.ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
