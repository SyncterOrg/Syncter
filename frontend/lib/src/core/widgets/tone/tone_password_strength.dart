import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import 'tone_tokens.dart';

/// How hard a new password is to guess.
enum PasswordStrength { tooShort, weak, fair, strong }

/// Rates a new password. Only the length is a rule; the rest is advice.
///
/// It counts the characters that do not follow from the ones before: a common
/// word counts as one, and a run ("aaa", "1234", "qwerty") or a repeated part
/// adds nothing.
///
/// shortcut: a short word list and no names or dates, so "strong" can be too
/// kind to a personal password. Use a zxcvbn port when that matters.
PasswordStrength passwordStrength(String password, {int minLength = 12}) {
  final text = password.trim();
  if (text.length < minLength) return PasswordStrength.tooShort;
  final folded = text.toLowerCase().replaceAll(_commonWords, '\u0000');
  var count = 0;
  for (var i = 0; i < folded.length; i++) {
    if (i >= 2) {
      final last = folded.substring(i - 2, i + 1);
      if (_runs.contains(last) || folded.indexOf(last) < i - 2) continue;
    }
    count++;
  }
  if (count < 8) return PasswordStrength.weak;
  return count < 16 ? PasswordStrength.fair : PasswordStrength.strong;
}

final _commonWords = RegExp(
  r'p[a@4][s$5]{2}w[o0]r[dt]|passwort|syncter|backup|welcome|letmein|iloveyou|'
  'sunshine|princess|football|baseball|superman|starwars|whatever|computer|'
  'dragon|monkey|master|shadow|secret|summer|winter|spring|autumn|admin|login|'
  'hello|trustno1',
);

final String _runs = () {
  const rows =
      'abcdefghijklmnopqrstuvwxyz 12345678901234567890 '
      'qwertyuiop asdfghjkl zxcvbnm';
  return '$rows ${rows.split('').reversed.join()}';
}();

/// Shows under a new-password field how strong [controller]'s text is, from
/// the first character on. It never blocks: the form keeps its own length rule.
class TonePasswordStrength extends StatelessWidget {
  const TonePasswordStrength({
    super.key,
    required this.controller,
    this.minLength = 12,
  });

  final TextEditingController controller;
  final int minLength;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        if (value.text.isEmpty) return const SizedBox.shrink();
        final strength = passwordStrength(value.text, minLength: minLength);
        final (role, text) = switch (strength) {
          PasswordStrength.tooShort => (
            null,
            'Use at least $minLength characters.',
          ),
          PasswordStrength.weak => (
            ToneRole.rose,
            'Weak. Easy to guess: add a few unrelated words.',
          ),
          PasswordStrength.fair => (
            ToneRole.amber,
            'Fair. A longer password is stronger.',
          ),
          PasswordStrength.strong => (ToneRole.green, 'Strong.'),
        };
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: 4,
                children: [
                  for (var bar = 1; bar <= 3; bar++)
                    Expanded(
                      child: AnimatedContainer(
                        duration: reduced ? Duration.zero : AppMotion.standard,
                        curve: AppMotion.standardCurve,
                        height: 4,
                        decoration: BoxDecoration(
                          color: role != null && bar <= strength.index
                              ? role.accent(brightness)
                              : mono.track,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Semantics(
                liveRegion: true,
                child: Text(
                  text,
                  style: context.toneCaption.copyWith(
                    fontSize: 12,
                    height: 17 / 12,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
