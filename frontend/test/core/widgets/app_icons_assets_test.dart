import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every QuietGlyph literal and tab icon has an SVG asset', () {
    final lib = Directory('lib');
    final names = <String>{};
    final literal = RegExp(r"QuietGlyph\(\s*'([^']+)'");
    final iconList = RegExp(r"_icons\s*=\s*\[([\s\S]*?)\]");
    final quoted = RegExp(r"'([^']+)'");
    for (final file
        in lib
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      names.addAll(literal.allMatches(source).map((m) => m.group(1)!));
      for (final list in iconList.allMatches(source)) {
        names.addAll(quoted.allMatches(list.group(1)!).map((m) => m.group(1)!));
      }
    }
    expect(names, isNotEmpty, reason: 'No UI icon names found in Dart source');
    expect(
      names,
      contains('folder-open'),
      reason: 'Tab icon scan did not find folder-open',
    );
    for (final name in names) {
      final asset = File('assets/icons/ui/$name.svg');
      expect(
        asset.existsSync() && asset.lengthSync() > 0,
        isTrue,
        reason: 'Missing UI icon: $name',
      );
    }
  });

  test('no SVG asset relies on CSS, which flutter_svg draws as black', () {
    final svgs = Directory('assets')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.svg'));
    expect(svgs, isNotEmpty);
    for (final svg in svgs) {
      expect(
        svg.readAsStringSync(),
        isNot(contains('<style')),
        reason: svg.path,
      );
    }
  });
}
