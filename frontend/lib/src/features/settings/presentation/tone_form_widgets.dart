import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Pushed Settings header: 28 / 700 title, muted 13.5
/// subtitle and the 18 px back arrow right-aligned above the title on phones
/// and at the right edge on desktop.
class ToneSettingsHeader extends StatelessWidget {
  const ToneSettingsHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 736;
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 28,
                height: 33 / 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.9,
                color: mono.ink,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13.5,
                  height: 20 / 13.5,
                  fontWeight: FontWeight.w400,
                  color: mono.muted,
                ),
              ),
            ],
          ],
        );
        final back = onBack == null ? null : _HeaderBackButton(onBack: onBack!);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [if (!wide) const SizedBox(height: 44), heading],
            ),
            if (back != null)
              Positioned(right: 0, top: wide ? -42 : -17, child: back),
          ],
        );
      },
    );
  }
}

class _HeaderBackButton extends StatelessWidget {
  const _HeaderBackButton({required this.onBack});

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
          child: const SizedBox(
            width: 44,
            height: 44,
            child: Align(
              alignment: Alignment.centerRight,
              child: _HeaderBackGlyph(),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderBackGlyph extends StatelessWidget {
  const _HeaderBackGlyph();

  @override
  Widget build(BuildContext context) {
    return QuietGlyph('arrow-left', size: 18, color: context.mono.muted);
  }
}

/// Sheet ghost action (design style: no fill, 44 px high, muted caps mono).
class ToneSheetGhostButton extends StatelessWidget {
  const ToneSheetGhostButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(ToneRadius.control),
        child: SizedBox(
          width: double.infinity,
          height: 44,
          child: Center(
            child: Text(
              label.toUpperCase(),
              style: context.toneButtonLabel.copyWith(
                color: enabled ? mono.muted : mono.faint,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Error copy. A known cause shows the specific message with the
/// provider name; an unknown one shows the design's generic copy. Raw
/// exception text never reaches the screen.
({String title, String body}) connectErrorCopy(
  Object? error, {
  String? providerLabel,
}) {
  final specific = error == null ? '' : uiErrorMessage(error, fallback: '');
  if (specific.isEmpty) {
    return (title: 'Something went wrong', body: 'An error occurred');
  }
  final label = providerLabel?.trim() ?? '';
  return (
    title: label.isEmpty ? "Couldn't connect" : "Couldn't connect to $label",
    body: specific,
  );
}

/// Disposes a sheet-local [TextEditingController] when the sheet route is
/// actually unmounted, after its closing animation finishes.
class ToneSheetControllerOwner extends StatefulWidget {
  const ToneSheetControllerOwner({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  State<ToneSheetControllerOwner> createState() =>
      _ToneSheetControllerOwnerState();
}

class _ToneSheetControllerOwnerState extends State<ToneSheetControllerOwner> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Stage timeline: done check, current filled dot, upcoming open dot.
class ToneStageTimeline extends StatelessWidget {
  const ToneStageTimeline({
    super.key,
    required this.stages,
    required this.current,
    this.role = ToneRole.cloud,
  });

  final List<String> stages;

  /// One-based current stage.
  final int current;
  final ToneRole role;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = role.accent(brightness);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < stages.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == stages.length - 1 ? 0 : 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: Center(
                    child: i + 1 < current
                        ? QuietGlyph('circle-check', size: 16, color: accent)
                        : Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: i + 1 == current ? accent : mono.canvas,
                              shape: BoxShape.circle,
                              border: i + 1 == current
                                  ? null
                                  : Border.all(color: mono.line, width: 1.2),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[i],
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      height: 16 / 12,
                      fontWeight: i + 1 == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: i + 1 <= current ? mono.ink : mono.faint,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
