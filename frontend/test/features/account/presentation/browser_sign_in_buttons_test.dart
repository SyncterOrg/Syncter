import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/features/account/application/account_browser_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/browser_sign_in_buttons.dart';

Future<void> _pump(
  WidgetTester tester,
  List<Override> overrides,
  void Function(String) onPick,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BrowserSignInButtons(onPick: onPick),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a button for each provider the server lists', (
    tester,
  ) async {
    final picked = <String>[];
    await _pump(tester, [
      accountBrowserProvidersProvider.overrideWith(
        (ref) async => ['google', 'apple', 'microsoft', 'github', 'company'],
      ),
    ], picked.add);

    for (final key in ['google', 'apple', 'microsoft', 'github', 'company']) {
      expect(find.byKey(BrowserSignInKeys.method(key)), findsOneWidget);
    }
    await tester.tap(find.byKey(BrowserSignInKeys.method('google')));
    expect(picked, ['google']);
  });

  testWidgets('Apple has its logo, a name and the size of the others', (
    tester,
  ) async {
    await _pump(tester, [
      accountBrowserProvidersProvider.overrideWith(
        (ref) async => ['google', 'apple', 'microsoft', 'github', 'company'],
      ),
    ], (_) {});

    final apple = find.byKey(BrowserSignInKeys.method('apple'));
    expect(
      find.descendant(of: apple, matching: find.byType(ProviderBrand)),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Continue with Apple'), findsOneWidget);
    for (final other in ['google', 'microsoft', 'github']) {
      expect(
        tester.getSize(find.byKey(BrowserSignInKeys.method(other))),
        tester.getSize(apple),
      );
    }
  });

  testWidgets('a provider the server does not list gets no button', (
    tester,
  ) async {
    await _pump(tester, [
      accountBrowserProvidersProvider.overrideWith(
        (ref) async => ['github', 'company'],
      ),
    ], (_) {});

    expect(find.byKey(BrowserSignInKeys.method('github')), findsOneWidget);
    expect(find.byKey(BrowserSignInKeys.method('google')), findsNothing);
    expect(find.byKey(BrowserSignInKeys.method('company')), findsOneWidget);
  });

  testWidgets('an empty list shows only the email form', (tester) async {
    await _pump(tester, [
      accountBrowserProvidersProvider.overrideWith((ref) async => const []),
    ], (_) {});

    expect(find.byKey(BrowserSignInKeys.divider), findsNothing);
    expect(find.byKey(BrowserSignInKeys.method('company')), findsNothing);
  });

  test('a list that cannot be loaded is empty, not an error', () async {
    final account = EngineAccount(
      serverUrl: () async => 'https://server.test',
      platform: 'macos',
      call: (export, input) async => throw StateError('offline'),
    );
    final container = ProviderContainer(
      overrides: [engineAccountProvider.overrideWith((ref) => account)],
    );
    addTearDown(container.dispose);

    expect(
      await container.read(accountBrowserProvidersProvider.future),
      isEmpty,
    );
  });
}
