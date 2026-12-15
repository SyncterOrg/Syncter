import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every icon name passed to the tone and quiet widgets in lib/ must have a
/// Lucide SVG in assets/icons/ui/, or the icon fails to load at runtime.
void main() {
  test('every referenced icon has an SVG asset', () {
    final patterns = <RegExp>[
      // Positional glyph arguments.
      RegExp(
        r"(?:Quiet(?:Glyph|Icon)|ToneIcon|ToneRowGlyph)\(\s*'([a-z0-9-]+)'",
      ),
      // Named glyph arguments on buttons, tiles, banners, toasts and fields.
      RegExp(r"\b(?:icon|glyph|actionIcon|prefixGlyph)\s*:\s*'([a-z0-9-]+)'"),
      // Local icon tables and assignments.
      RegExp(r"\bicon\s*=\s*'([a-z0-9-]+)'"),
      RegExp(r"_icons\s*=\s*\[([\s\S]*?)\]"),
    ];
    final quoted = RegExp(r"'([a-z0-9-]+)'");
    final missing = <String>{};
    var count = 0;
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final pattern in patterns) {
        for (final match in pattern.allMatches(source)) {
          final value = match.group(1)!;
          final names = pattern.pattern == r"_icons\s*=\s*\[([\s\S]*?)\]"
              ? quoted.allMatches(value).map((m) => m.group(1)!)
              : [value];
          for (final name in names) {
            count++;
            if (!File('assets/icons/ui/$name.svg').existsSync()) {
              missing.add('$name (${entity.path})');
            }
          }
        }
      }
    }
    expect(count, greaterThan(50));
    expect(missing, isEmpty);
  });

  test('the icon scan sees the tone widgets', () {
    final names = <String>{};
    final pattern = RegExp(
      r"\b(?:icon|glyph|actionIcon|prefixGlyph)\s*:\s*'([a-z0-9-]+)'",
    );
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      names.addAll(pattern.allMatches(source).map((m) => m.group(1)!));
    }
    expect(names, contains('hard-drive-upload'));
    expect(names, contains('log-out'));
  });
}
