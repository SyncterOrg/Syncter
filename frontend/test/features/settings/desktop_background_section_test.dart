import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/desktop/desktop_native_stub.dart' as stub;
import 'package:syncter/src/core/desktop/desktop_ports.dart';
import 'package:syncter/src/core/desktop/desktop_preferences.dart';
import 'package:syncter/src/core/desktop/desktop_shell.dart';
import 'package:syncter/src/core/desktop/desktop_shell_provider.dart';
import 'package:syncter/src/core/desktop/tray_menu_model.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/settings/presentation/desktop_background_section.dart';

class _Host implements DesktopShellHost {
  @override
  Future<void> savePreferences(DesktopPreferences preferences) async {}
  @override
  RunningWork? runningWork() => null;
  @override
  Future<bool> confirmQuit(RunningWork work) async => false;
  @override
  Future<void> finishWaitingActions() async {}
  @override
  Future<void> stopScheduler() async {}
  @override
  Future<void> exitApp() async {}
  @override
  void navigate(TrayActionKind destination) {}
  @override
  Future<bool> showCloseNotice({
    required String title,
    required String body,
  }) async => true;
  @override
  Future<void> pauseAll() async {}
  @override
  Future<void> resumeAll() async {}
  @override
  Future<void> pauseJob(String jobId) async {}
  @override
  Future<void> cancelJob(String jobId) async {}
}

class _Login implements LoginItemPort {
  bool enabled = true;
  @override
  bool get isSupported => true;
  @override
  void configure(String executablePath, List<String> arguments) {}
  @override
  bool? get isEnabled => enabled;
  @override
  bool enable() => true;
  @override
  bool disable() => true;
}

Future<DesktopShell> _shell(
  WidgetTester tester, {
  required DesktopPreferences prefs,
  _Login? login,
}) async {
  final shell = DesktopShell(
    window: const NoopDesktopWindowPort(),
    tray: const NoopDesktopTrayPort(),
    loginItem: login ?? _Login(),
    host: _Host(),
    platform: DesktopPlatform.macos,
  );
  shell.preferences.value = prefs;
  return shell;
}

Future<void> _pump(WidgetTester tester, DesktopShell shell) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [desktopShellProvider.overrideWithValue(shell)],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: DesktopBackgroundSection(rowHeight: 64),
          ),
        ),
      ),
    ),
  );
}

void main() {
  const registered = DesktopPreferences(loginItemRegistered: true);

  testWidgets('a change in the system settings shows on return', (
    tester,
  ) async {
    final login = _Login();
    final shell = await _shell(tester, prefs: registered, login: login);
    await _pump(tester, shell);
    expect(find.textContaining('Needs approval'), findsNothing);

    login.enabled = false;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(
      find.text('Needs approval in System Settings > Login Items.'),
      findsOneWidget,
    );
  });

  testWidgets('both states fit a narrow window with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final shell = await _shell(tester, prefs: registered);
    await _pump(tester, shell);
    expect(tester.takeException(), isNull);
    shell.preferences.value = registered.copyWith(keepRunning: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('the stub port set is inert', () {
    expect(stub.nativeStartedAtLoginEnvironment(), isFalse);
  });

  testWidgets('Keep running on shows both rows and the login subtitle', (
    tester,
  ) async {
    final shell = await _shell(tester, prefs: registered);
    await _pump(tester, shell);

    expect(find.text('Keep running in the menu bar'), findsOneWidget);
    expect(find.text('Start at login'), findsOneWidget);
    expect(
      find.text('Closing the window keeps Syncter running, so backups go on.'),
      findsOneWidget,
    );
    expect(
      find.text('Syncter starts in the menu bar, without a window.'),
      findsOneWidget,
    );
  });

  testWidgets('Keep running off greys out Start at login', (tester) async {
    final shell = await _shell(
      tester,
      prefs: const DesktopPreferences(keepRunning: false),
    );
    await _pump(tester, shell);

    expect(find.text('Closing the window quits Syncter.'), findsOneWidget);
    expect(find.text('Backups stop when you close the window'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Start at login'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Opacity && widget.opacity == 0.5,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Start at login needs “Keep running in the menu bar” on.'),
      findsOneWidget,
    );
  });

  testWidgets('tapping Keep running flips the switch in the shell', (
    tester,
  ) async {
    final shell = await _shell(tester, prefs: const DesktopPreferences());
    await _pump(tester, shell);

    await tester.tap(find.text('Keep running in the menu bar'));
    await tester.pump();

    expect(shell.preferences.value.keepRunning, isFalse);
  });
}
