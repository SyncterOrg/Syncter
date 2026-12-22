import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fails when any visible paragraph on screen is clipped with an ellipsis.
void expectNoEllipsizedText(WidgetTester tester, {String? context}) {
  final paragraphs = tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  );
  for (final paragraph in paragraphs) {
    if (!paragraph.didExceedMaxLines) continue;
    final text = paragraph.text.toPlainText();
    fail(
      '${context == null ? '' : '$context: '}'
      'text is ellipsized at 320 px / 1.3x: "$text"',
    );
  }
}

/// Checks one label is rendered without ellipsis.
void expectLabelNotEllipsized(WidgetTester tester, String text) {
  final finder = find.text(text);
  expect(finder, findsWidgets, reason: 'label not found: "$text"');
  for (final paragraph in tester.renderObjectList<RenderParagraph>(finder)) {
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: '"$text" is ellipsized',
    );
  }
}

bool _fontsLoaded = false;

/// Loads the bundled Inter and JetBrains Mono fonts so text metrics in the
/// responsive tests match the shipped app instead of the test fallback font.
Future<void> loadToneTestFonts() async {
  if (_fontsLoaded) return;
  final inter = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/inter/Inter-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/inter/Inter-Medium.ttf'))
    ..addFont(rootBundle.load('assets/fonts/inter/Inter-Bold.ttf'));
  final mono = FontLoader('JetBrains Mono')
    ..addFont(
      rootBundle.load('assets/fonts/jetbrainsmono/JetBrainsMono-Regular.ttf'),
    );
  await Future.wait([inter.load(), mono.load()]);
  _fontsLoaded = true;
}
