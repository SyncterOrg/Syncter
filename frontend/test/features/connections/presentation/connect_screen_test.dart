import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_steps.dart';
import 'package:syncter/src/features/connections/application/connect_controller.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/connections/presentation/connect_screen.dart';

class _TestConnectController extends ConnectController {
  Object? startError;
  int startOAuthCalls = 0;
  int staticCalls = 0;

  @override
  Future<Connection> startWithStaticConfig({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
  }) async {
    staticCalls++;
    throw startError!;
  }

  @override
  AsyncValue<ConnectProgressState> build() =>
      const AsyncData(ConnectProgressState.idle());

  void setDone({String detail = 'Google Drive is connected and ready.'}) {
    state = AsyncData(
      ConnectProgressState(
        step: ConnectStep.done,
        provider: 'google',
        title: 'Connected',
        detail: detail,
      ),
    );
  }

  void setProgress(ConnectStep step, {String provider = 'google'}) {
    state = AsyncData(
      ConnectProgressState(
        step: step,
        provider: provider,
        title: 'Preparing Google Drive connection',
        detail: 'Building the local connection profile.',
      ),
    );
  }

  @override
  Future<void> startOAuth({
    required String provider,
    bool useCustomProviderCredentials = false,
    String? clientIdHint,
    String? reconnectConnectionId,
    Map<String, String>? existingRcloneConfig,
  }) async {
    startOAuthCalls++;
    state = AsyncError(startError!, StackTrace.current);
  }
}

Future<ProviderContainer> _pumpConnect(
  WidgetTester tester,
  _TestConnectController Function() create, {
  String? reconnectConnectionId,
}) async {
  final container = ProviderContainer(
    overrides: [connectControllerProvider.overrideWith(create)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: ConnectScreen(reconnectConnectionId: reconnectConnectionId),
      ),
    ),
  );
  await tester.pump();
  return container;
}

Future<void> _startGoogleSignIn(WidgetTester tester) async {
  await tester.tap(find.text('Google Drive'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('SIGN IN'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('done and the Connected! toast have no Cancel or progress', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        connectControllerProvider.overrideWith(_TestConnectController.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const ConnectScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Use cloud storage'), findsOneWidget);

    final controller = container.read(
      connectControllerProvider.notifier,
    ) as _TestConnectController;
    controller.setDone();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Connected!'), findsNWidgets(2));
    expect(
      find.text('The connection succeeded and the backup is available to use.'),
      findsOneWidget,
    );
    expect(find.text('Google Drive is connected and ready.'), findsOneWidget);
    expect(find.byType(ToneSteps), findsNothing);
    expect(find.byType(ToneProgressBar), findsNothing);
    expect(find.text('CANCEL'), findsNothing);

    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Use cloud storage'), findsOneWidget);
  });

  testWidgets('error shows the design layout and hides raw errors', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await _pumpConnect(tester, () {
      return _TestConnectController()
        ..startError = Exception('raw-boom token=super-secret');
    });
    await _startGoogleSignIn(tester);

    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.text('An error occurred'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Details'), findsNothing);
    expect(find.textContaining('raw-boom'), findsNothing);
    expect(find.textContaining('super-secret'), findsNothing);
    expect(find.byType(ToneProgressBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('error keeps the specific message when the cause is known', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await _pumpConnect(tester, () {
      return _TestConnectController()
        ..startError = Exception('request timed out');
    });
    await _startGoogleSignIn(tester);

    expect(find.text("Couldn't connect to Google Drive"), findsOneWidget);
    expect(
      find.text(
        'That took too long and timed out. Check your connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Something went wrong'), findsNothing);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('steps follow the nine-stage timeline and never go back', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final container = await _pumpConnect(tester, _TestConnectController.new);
    final controller = container.read(
      connectControllerProvider.notifier,
    ) as _TestConnectController;

    controller.setProgress(ConnectStep.creatingRemoteConfig);
    await tester.pump();
    expect(find.text('Step 5 of 9'), findsOneWidget);
    expect(find.text('Build the remote configuration'), findsOneWidget);

    controller.setProgress(ConnectStep.savingConnection);
    await tester.pump();
    expect(find.text('Step 9 of 9'), findsOneWidget);
    expect(find.text('Save the backup location'), findsOneWidget);

    controller.setProgress(
      ConnectStep.savingConnection,
      provider: 'cloudflare',
    );
    await tester.pump();
    expect(find.text('Step 7 of 7'), findsOneWidget);
    expect(find.text('Save the backup location'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('Connect SFTP sheet shows the local-network notice', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final container = await _pumpConnect(tester, () {
      return _TestConnectController()
        ..startError = const FfiException(
          'local network denied',
          code: 'LOCAL_NETWORK_DENIED',
        );
    });
    await tester.tap(find.text('SFTP'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(AppTestKeys.connectionField('host')),
      'nas.local',
    );
    await tester.enterText(
      find.byKey(AppTestKeys.connectionField('username')),
      'alex',
    );
    await tester.enterText(
      find.byKey(AppTestKeys.connectionField('password')),
      'secret',
    );
    await tester.ensureVisible(find.text('SAVE CONNECTION'));
    await tester.tap(find.text('SAVE CONNECTION'));
    await tester.pumpAndSettle();

    expect(find.text('Connect SFTP server'), findsOneWidget);
    expect(find.text('Local network access is off'), findsOneWidget);
    expect(
      find.text('Allow Syncter to reach devices in your home network.'),
      findsOneWidget,
    );
    expect(find.text('SETTINGS'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.textContaining('local network denied'), findsNothing);
    final controller =
        container.read(connectControllerProvider.notifier)
            as _TestConnectController;
    expect(controller.staticCalls, 1);
    expect(tester.takeException(), isNull);
  });
}
