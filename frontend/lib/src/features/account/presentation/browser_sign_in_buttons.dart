import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../application/account_browser_providers.dart';

abstract final class BrowserSignInKeys {
  static const divider = ValueKey('account.browser.divider');
  static ValueKey<String> method(String method) =>
      ValueKey('account.browser.$method');
}

/// The provider names as the buttons show them. Company sign-in is always
/// written in capitals on the board, as its button label.
String browserMethodLabel(String method) => switch (method) {
  'google' => 'Google',
  'apple' => 'Apple',
  'microsoft' => 'Microsoft',
  'github' => 'GitHub',
  'company' => 'Company sign-in (SSO)',
  _ => method,
};

/// The browser sign-in buttons, one per method the server lists, under a
/// divider. Renders nothing while loading or when the list is empty.
class BrowserSignInButtons extends ConsumerWidget {
  const BrowserSignInButtons({super.key, required this.onPick});

  /// Runs with the method the person tapped.
  final void Function(String method) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final methods =
        ref.watch(accountBrowserProvidersProvider).asData?.value ?? const [];
    if (methods.isEmpty) return const SizedBox.shrink();
    final social = [
      for (final m in methods)
        if (m != 'company') m,
    ];
    final hasCompany = methods.contains('company');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Row(
          key: BrowserSignInKeys.divider,
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('or continue with', style: context.toneBody),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 16),
        if (social.isNotEmpty) ...[
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final method in social)
                _LogoButton(
                  key: BrowserSignInKeys.method(method),
                  method: method,
                  onPressed: () => onPick(method),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (hasCompany)
          ToneButton(
            key: BrowserSignInKeys.method('company'),
            label: browserMethodLabel('company'),
            kind: ToneButtonKind.secondary,
            expand: true,
            semanticsLabel: 'Continue with ${browserMethodLabel('company')}',
            onPressed: () => onPick('company'),
          ),
      ],
    );
  }
}

/// A square with the logo of one provider. Apple's rules for its button: only
/// the logo in black or white, no smaller than the other buttons.
class _LogoButton extends StatelessWidget {
  const _LogoButton({super.key, required this.method, required this.onPressed});

  final String method;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Semantics(
      button: true,
      label: 'Continue with ${browserMethodLabel(method)}',
      excludeSemantics: true,
      onTap: onPressed,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          fixedSize: const Size.square(56),
          padding: EdgeInsets.zero,
          side: BorderSide(color: mono.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ToneRadius.control),
          ),
        ),
        child: ProviderBrand(
          method,
          size: 24,
          color: method == 'apple' || method == 'github' ? mono.ink : null,
        ),
      ),
    );
  }
}
