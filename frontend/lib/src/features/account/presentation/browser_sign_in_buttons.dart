import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
        for (var i = 0; i < social.length; i += 2) ...[
          Row(
            children: [
              Expanded(child: _button(social[i])),
              const SizedBox(width: 8),
              Expanded(
                child: i + 1 < social.length
                    ? _button(social[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (hasCompany) _button('company'),
      ],
    );
  }

  Widget _button(String method) {
    return ToneButton(
      key: BrowserSignInKeys.method(method),
      label: browserMethodLabel(method),
      kind: ToneButtonKind.secondary,
      expand: true,
      semanticsLabel: 'Continue with ${browserMethodLabel(method)}',
      onPressed: () => onPick(method),
    );
  }
}
