import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every QuietGlyph/QuietIcon name used in lib/ must have a Lucide SVG in
/// assets/icons/ui/, or the icon fails to load at runtime.
void main() {
  test('every referenced Lucide glyph has an asset', () {
    final usage = RegExp(r"(?:Quiet(?:Glyph|Icon)\(\s*|glyph:\s*)'([a-z0-9-]+)'");
    final missing = <String>{};
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final match in usage.allMatches(entity.readAsStringSync())) {
        final name = match.group(1)!;
        if (!File('assets/icons/ui/$name.svg').existsSync()) {
          missing.add('$name (${entity.path})');
        }
      }
    }
    expect(missing, isEmpty);
  });
}
