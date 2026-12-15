import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';

const vaultTestPassword = 'correct horse battery staple';
const vaultTestNewPassword = 'a newer correct horse battery';

const vaultTestSizes = [Size(390, 844), Size(1280, 800)];

/// A fast KDF vault backed by memory, so widget tests never touch disk.
Future<VaultService> newVaultService() async {
  final vault = VaultService(
    store: MemoryVaultStore(),
    params: VaultKdfParams.test,
  );
  await vault.init();
  return vault;
}

Future<void> pumpVaultScreen(
  WidgetTester tester, {
  required VaultService vault,
  required Widget screen,
  required Size size,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultServiceProvider.overrideWithValue(vault), ...overrides],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: screen,
      ),
    ),
  );
  await tester.pump();
}

/// Pushes [screen] above a host page so the test can leave the screen while
/// an undo toast is counting down.
Future<void> pumpPushedVaultScreen(
  WidgetTester tester, {
  required VaultService vault,
  required Widget screen,
  required Size size,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [vaultServiceProvider.overrideWithValue(vault), ...overrides],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('host.open'),
                onPressed: () =>
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => screen)),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('host.open')));
  await tester.pumpAndSettle();
}

VaultGateController vaultController(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
    listen: false,
  );
  return container.read(vaultGateControllerProvider.notifier);
}

VaultGateState vaultGateState(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
    listen: false,
  );
  return container.read(vaultGateControllerProvider);
}

Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String reason = 'Condition was not met before the test timed out.',
  int steps = 250,
}) async {
  for (var step = 0; step < steps; step++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail(reason);
}

Future<void> enterVaultText(
  WidgetTester tester,
  Key fieldKey,
  String text,
) async {
  final finder = find.byKey(fieldKey);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> tapVaultKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

bool primaryButtonEnabled(WidgetTester tester, Key key) {
  final button = tester.widget<ToneButton>(
    find.descendant(of: find.byKey(key), matching: find.byType(ToneButton)),
  );
  return button.onPressed != null;
}

/// Completes [Clipboard.setData] in the widget test binding, which otherwise
/// leaves the platform call unanswered.
void mockClipboard(WidgetTester tester) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => null,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
}
