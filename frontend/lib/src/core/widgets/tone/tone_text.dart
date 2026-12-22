import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'tone_tokens.dart';

/// Inline error line, rose ink, announced to screen readers.
class ToneErrorNote extends StatelessWidget {
  const ToneErrorNote(this.message, {super.key, this.size = 13.5});

  final String message;
  final double size;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    // Dark designs draw the note in the rose role (#FDA4AF); the mono danger
    // token (#C55454) is for surfaces, not for this text.
    final danger = brightness == Brightness.dark
        ? ToneRole.rose.accent(Brightness.dark)
        : context.mono.danger;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Text(
        message,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: size,
          height: size == 13.5 ? 19 / 13.5 : 17 / size,
          fontWeight: FontWeight.w400,
          color: danger,
        ),
      ),
    );
  }
}

/// Quiet helper line, 12 px subtle.
class ToneHint extends StatelessWidget {
  const ToneHint(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        height: 17 / 12,
        fontWeight: FontWeight.w400,
        color: context.mono.subtle,
      ),
    );
  }
}

/// Muted body copy, 13.5 / 20.
class ToneBody extends StatelessWidget {
  const ToneBody(this.message, {super.key, this.color});

  final String message;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: context.toneBody.copyWith(color: color ?? context.mono.muted),
    );
  }
}

/// Note line under fields/sections (12.5 muted, 17 line height).
class ToneNote extends StatelessWidget {
  const ToneNote(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 12.5,
        height: 17 / 12.5,
        color: color ?? context.mono.muted,
      ),
    );
  }
}
