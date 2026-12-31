import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Window width from which a page has room for a 400 px column beside its main
/// one. Tablets held upright, unfolded phones and small windows stack instead.
const double toneTwoColumnBreakpoint = 1100;

/// The seven Screen tone roles, as start→end gradients.
///
/// Roles carry meaning, not decoration: a colour always says the same thing on
/// every screen (see the design source's `ROLE` table). [start] is the dark
/// canvas value, [end] the light one — the same `acc()` rule the design uses.
enum ToneRole {
  device('#7DB2FF', '#3468E8', button: ('#066BFF', '#3468E8')),
  cloud('#8AD1FF', '#2F7BF6', button: ('#0079C7', '#196DF5')),
  green('#6EE7B7', '#059669', button: ('#168559', '#04855D')),
  amber(
    '#FCD34D',
    '#F59E0B',
    button: ('#927002', '#A26807'),
    lightAccent: '#A84E08',
  ),
  violet('#C4B5FD', '#7C3AED', button: ('#7957FA', '#7C3AED')),
  rose('#FDA4AF', '#E11D48', button: ('#EA0521', '#E11D48')),
  teal('#5EEAD4', '#0D9488', button: ('#118371', '#0C8378'));

  const ToneRole(
    this._start,
    this._end, {
    required (String, String) button,
    String? lightAccent,
  }) : _button = button,
       _lightAccent = lightAccent;

  final String _start;
  final String _end;
  final (String, String) _button;
  final String? _lightAccent;

  /// The gradient's dark-canvas colour.
  Color get start => Color(_hex(_start));

  /// The gradient's light-canvas colour.
  Color get end => Color(_hex(_end));

  /// Role colour for text, a glyph, line or dot on this canvas: start on dark,
  /// end on light. Amber's end is too pale to read on white, so its light
  /// accent is a darker amber.
  Color accent(Brightness brightness) =>
      brightness == Brightness.dark ? start : Color(_hex(_lightAccent ?? _end));

  /// The full role gradient, top-left → bottom-right (the design's `url(#g)`).
  LinearGradient get gradient => _diagonal(start, end);

  /// The role gradient behind a white button label: the same hues, dark enough
  /// for 4.5:1 contrast at every point.
  LinearGradient get buttonGradient =>
      _diagonal(Color(_hex(_button.$1)), Color(_hex(_button.$2)));

  static LinearGradient _diagonal(Color from, Color to) => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [from, to],
  );

  static int _hex(String value) {
    var hex = value.replaceFirst('#', '');
    if (hex.length == 6) hex = 'FF$hex';
    return int.parse(hex, radix: 16);
  }
}

/// Radius tokens from the design's Radius collection.
abstract final class ToneRadius {
  /// Inputs, buttons and segmented controls.
  static const double control = 12;

  /// Cards and grouped rows.
  static const double card = 16;

  /// Popovers, menus and floating lists.
  static const double floating = 20;

  /// Bottom sheets and side panels.
  static const double sheet = 28;

  /// Pills: the activity pill and the floating tab bar (29, drawn on a 64 px
  /// bar so the visible capsule reads as fully rounded).
  static const double pill = 29;

  /// Corner radius of a role tile: 28% of its size.
  static double tile(double size) => size * 0.28;
}

/// Spacing tokens from the design's Space collection.
abstract final class ToneSpace {
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 24;
  static const double s6 = 32;
  static const double s7 = 40;
  static const double s8 = 48;
}

/// Screen tone type scale (`TYPE_SCALE` in the design source).
extension ToneText on BuildContext {
  TextStyle _base({
    required double size,
    required double height,
    required FontWeight weight,
    required double tracking,
    required Color color,
  }) {
    return TextStyle(
      fontFamily: 'Inter',
      fontSize: size,
      height: height / size,
      fontWeight: weight,
      letterSpacing: tracking,
      color: color,
    );
  }

  /// 32 / 700 / 36 / −1.0 — the large tab-root title.
  TextStyle get toneTabTitle => _base(
    size: 32,
    height: 36,
    weight: FontWeight.w700,
    tracking: -1.0,
    color: mono.ink,
  );

  /// 28 / 700 / 32 / −0.9 — a pushed screen's title.
  TextStyle get tonePushedTitle => _base(
    size: 28,
    height: 32,
    weight: FontWeight.w700,
    tracking: -0.9,
    color: mono.ink,
  );

  /// 22 / 600 / 27 / −0.5 — status and empty-state card titles.
  TextStyle get toneCardTitle => _base(
    size: 22,
    height: 27,
    weight: FontWeight.w600,
    tracking: -0.5,
    color: mono.ink,
  );

  /// 20 / 600 / 26 / −0.4 — sheet titles.
  TextStyle get toneSheetTitle => _base(
    size: 20,
    height: 26,
    weight: FontWeight.w600,
    tracking: -0.4,
    color: mono.ink,
  );

  /// 15 / 600 / 20 / 0 — list-row titles.
  TextStyle get toneRowTitle => _base(
    size: 15,
    height: 20,
    weight: FontWeight.w600,
    tracking: 0,
    color: mono.ink,
  );

  /// 13.5 / 400 / 20 / 0 — body copy.
  TextStyle get toneBody => _base(
    size: 13.5,
    height: 20,
    weight: FontWeight.w400,
    tracking: 0,
    color: mono.muted,
  );

  /// 11.5 / 400 / 16 / 0 — captions and metadata.
  TextStyle get toneCaption => _base(
    size: 11.5,
    height: 16,
    weight: FontWeight.w400,
    tracking: 0,
    color: mono.muted,
  );

  /// Caps 10 mono section label (JetBrains Mono, +1.4 tracking).
  TextStyle get toneSectionLabel => TextStyle(
    fontFamily: 'JetBrains Mono',
    fontSize: 10,
    height: 14 / 10,
    fontWeight: FontWeight.w400,
    letterSpacing: 1.4,
    color: mono.subtle,
  );

  /// Button and toast-action labels: caps 11.5 mono, +1.4 tracking.
  TextStyle get toneButtonLabel => TextStyle(
    fontFamily: 'JetBrains Mono',
    fontSize: 11.5,
    height: 16 / 11.5,
    fontWeight: FontWeight.w400,
    letterSpacing: 1.4,
  );
}

/// Screen tone effects that are not colours.
extension ToneFx on BuildContext {
  /// The floating-surface drop shadow (blur 40, offset 0/16, spread −12).
  List<BoxShadow> get toneFloatShadow => mono.floatShadow;
}
