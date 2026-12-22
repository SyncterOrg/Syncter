import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The 17 exported halftone illustration subjects. Each ships as
/// `assets/illustrations/<subject>-dark.svg` and `-light.svg`.
enum ToneIllustrationSubject {
  protected,
  first,
  restore,
  offline,
  sync,
  error,
  conflict,
  files,
  search,
  share,
  signin,
  recovery,
  locked,
  done,
  devices,
  connect,
  paused,

  /// The amber empty-side card's art (the amber card never
  /// carries the rose error art).
  skipped,
}

/// The Screen tone illustration: picks the `-dark` or `-light` asset from the
/// ambient brightness, drawn at a 4:3 box (`height = 0.75 * size`, the design's
/// `art()` ratio).
class ToneIllustration extends StatelessWidget {
  const ToneIllustration(
    this.subject, {
    super.key,
    this.size = 160,
    this.excludeFromSemantics = true,
    this.alignment = Alignment.center,
  });

  /// Which scene to draw.
  final ToneIllustrationSubject subject;

  /// Box width in px; the height follows the 4:3 art ratio.
  final double size;

  /// Decorative by default: the empty state's title and body already say what
  /// the picture says, so screen readers skip it unless asked not to.
  final bool excludeFromSemantics;

  /// How the art sits in its box.
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final suffix = Theme.of(context).brightness == Brightness.dark
        ? 'dark'
        : 'light';
    final picture = SvgPicture.asset(
      'assets/illustrations/${subject.name}-$suffix.svg',
      width: size,
      height: size * 0.75,
      alignment: alignment,
    );
    return excludeFromSemantics ? ExcludeSemantics(child: picture) : picture;
  }
}
