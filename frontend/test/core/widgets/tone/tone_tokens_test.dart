import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';

void main() {
  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    test('theme extension carries Screen tone tokens for $brightness', () {
      final theme = AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: brightness,
      );
      final mono = theme.extension<MonoTokens>()!;

      expect(
        mono.canvas,
        dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      );
      expect(
        mono.surface,
        dark ? const Color(0xFF0A0A0A) : const Color(0xFFFAFAFA),
      );
      expect(
        mono.raised,
        dark ? const Color(0xFF151515) : const Color(0xFFF2F2F2),
      );
      expect(
        mono.soft,
        dark ? const Color(0xFF26262A) : const Color(0xFFEDEEF0),
      );
      expect(
        mono.muted,
        dark ? const Color(0xFF939393) : const Color(0xFF6C6C6C),
      );
      expect(
        mono.subtle,
        dark ? const Color(0xFF878787) : const Color(0xFF787878),
      );
      expect(
        mono.faint,
        dark ? const Color(0xFF5D5D5D) : const Color(0xFFA2A2A2),
      );
      expect(
        mono.line,
        dark ? const Color(0x1AFFFFFF) : const Color(0x170A0A0A),
      );
      expect(
        mono.track,
        dark ? const Color(0x1FFFFFFF) : const Color(0x140A0A0A),
      );
      expect(mono.ok, dark ? const Color(0xFF7FB79A) : const Color(0xFF3F8F69));
      expect(
        mono.sheet,
        dark ? const Color(0xFF0C0C0C) : const Color(0xFFFFFFFF),
      );
      expect(
        mono.scrim,
        dark ? const Color(0xB8000000) : const Color(0x470A0A0A),
      );
      expect(
        mono.tab,
        dark ? const Color(0xE60F0F0F) : const Color(0xEBFFFFFF),
      );
      expect(
        mono.tabActive,
        dark ? const Color(0x17FFFFFF) : const Color(0x0D0A0A0A),
      );
      expect(mono.floatShadow, hasLength(1));
      expect(mono.floatShadow.single.offset, const Offset(0, 16));
      expect(mono.floatShadow.single.blurRadius, 40);
      expect(mono.floatShadow.single.spreadRadius, -12);
    });
  }

  test('ToneRole carries the seven role gradients and accent rule', () {
    expect(ToneRole.values, hasLength(7));
    const expected = {
      ToneRole.device: ('#7DB2FF', '#3468E8'),
      ToneRole.cloud: ('#8AD1FF', '#2F7BF6'),
      ToneRole.green: ('#6EE7B7', '#059669'),
      ToneRole.amber: ('#FCD34D', '#F59E0B'),
      ToneRole.violet: ('#C4B5FD', '#7C3AED'),
      ToneRole.rose: ('#FDA4AF', '#E11D48'),
      ToneRole.teal: ('#5EEAD4', '#0D9488'),
    };
    for (final entry in expected.entries) {
      final role = entry.key;
      final (start, end) = entry.value;
      expect(
        role.start,
        Color(int.parse('FF${start.substring(1)}', radix: 16)),
      );
      expect(role.end, Color(int.parse('FF${end.substring(1)}', radix: 16)));
      expect(role.accent(Brightness.dark), role.start);
      expect(
        role.accent(Brightness.light),
        role == ToneRole.amber ? const Color(0xFFA84E08) : role.end,
      );
      expect(role.gradient.colors, [role.start, role.end]);
    }
  });

  test('white button labels keep 4.5:1 along every role gradient', () {
    for (final role in ToneRole.values) {
      final [from, to] = role.buttonGradient.colors;
      for (var t = 0.0; t <= 1; t += 0.05) {
        expect(
          _contrast(Colors.white, Color.lerp(from, to, t)!),
          greaterThanOrEqualTo(4.5),
          reason: '$role at $t',
        );
      }
    }
  });

  test('amber text keeps 4.5:1 on every light surface', () {
    final mono = AppThemeBuilder.build(
      preset: AppThemeCatalog.presets.first,
      brightness: Brightness.light,
    ).extension<MonoTokens>()!;
    final amber = ToneRole.amber.accent(Brightness.light);
    for (final surface in [mono.canvas, mono.surface, mono.raised, mono.soft]) {
      expect(_contrast(amber, surface), greaterThanOrEqualTo(4.5));
    }
  });

  test('radius constants match the design Radius collection', () {
    expect(ToneRadius.control, 12);
    expect(ToneRadius.card, 16);
    expect(ToneRadius.floating, 20);
    expect(ToneRadius.sheet, 28);
    expect(ToneRadius.pill, 29);
    expect(ToneRadius.tile(40), closeTo(11.2, 0.001));
  });
}

double _contrast(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}
