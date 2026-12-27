import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_password_strength.dart';

void main() {
  for (final (password, expected) in [
    ('short', PasswordStrength.tooShort),
    // Spaces around it do not count, as in the engine's rule.
    ('   short1234   ', PasswordStrength.tooShort),
    ('aaaaaaaaaaaa', PasswordStrength.weak),
    ('123456789012', PasswordStrength.weak),
    ('210987654321', PasswordStrength.weak),
    ('qwertyuiop12', PasswordStrength.weak),
    ('abcabcabcabc', PasswordStrength.weak),
    ('Password1234', PasswordStrength.weak),
    ('P@ssw0rd2026!', PasswordStrength.weak),
    ('sunshine2026', PasswordStrength.weak),
    ('Tr0ub4dor&3x', PasswordStrength.fair),
    ('k9#Vq2!xLm7z', PasswordStrength.fair),
    ('correct horse battery staple', PasswordStrength.strong),
    ('k9#Vq2!xLm7zR4&wT', PasswordStrength.strong),
  ]) {
    test('"$password" is ${expected.name}', () {
      expect(passwordStrength(password), expected);
    });
  }

  test('a form with another length rule passes it in', () {
    expect(passwordStrength('k9#Vq2!x'), PasswordStrength.tooShort);
    expect(passwordStrength('k9#Vq2!x', minLength: 8), PasswordStrength.fair);
  });

  testWidgets('it follows the field and is empty with it', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TonePasswordStrength(controller: controller)),
      ),
    );
    expect(find.byType(Text), findsNothing);
    controller.text = 'short';
    await tester.pump();
    expect(find.text('Use at least 12 characters.'), findsOneWidget);
    controller.text = 'aaaaaaaaaaaa';
    await tester.pump();
    expect(find.textContaining('Weak.'), findsOneWidget);
    controller.text = 'correct horse battery staple';
    await tester.pump();
    expect(find.text('Strong.'), findsOneWidget);
    controller.clear();
    await tester.pump();
    expect(find.byType(Text), findsNothing);
  });
}
