import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_steps.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/application/connect_controller.dart';
import 'package:syncter/src/features/connections/presentation/connect_screen.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

class _TestConnectController extends ConnectController {
  Object? startError;
  int startOAuthCalls = 0;
  int staticCalls = 0;
  final staticConfigs = <Map<String, String>>[];
  final reconnects = <RepositoryConfig?>[];
  final webAnswers = <Uri>[];
  final ownApps = <bool>[];

  @override
  Future<void> startWithStaticConfig({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
    RepositoryConfig? reconnect,
  }) async {
    staticCalls++;
    staticConfigs.add(rcloneConfig);
    reconnects.add(reconnect);
    if (startError != null) throw startError!;
  }

  @override
  Future<void> resumeFromWebCallback(
    Uri answer, {
    RepositoryConfig? reconnect,
  }) async {
    webAnswers.add(answer);
    reconnects.add(reconnect);
  }

  @override
  AsyncValue<ConnectProgressState> build() =>
      const AsyncData(ConnectProgressState.idle());

  void setDone({
    String detail = 'Google Drive is connected and ready.',
    String? resultConnectionId = 'c1',
  }) {
    state = AsyncData(
      ConnectProgressState(
        step: ConnectStep.done,
        provider: 'google',
        title: 'Connected',
        detail: detail,
        resultConnectionId: resultConnectionId,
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
    RepositoryConfig? reconnect,
  }) async {
    startOAuthCalls++;
    ownApps.add(useCustomProviderCredentials);
    reconnects.add(reconnect);
    if (startError != null) state = AsyncError(startError!, StackTrace.current);
  }
}

/// The server's store of own apps. [saved] is what the account already keeps.
class _OwnAppClient extends Fake implements SyncClientService {
  _OwnAppClient({this.saved = false});

  bool saved;
  final puts = <(String, String?)>[];

  @override
  Future<CustomOAuthAppSummary> getCustomOAuthAppSummary(
    String provider,
  ) async => CustomOAuthAppSummary(
    provider: provider,
    configured: saved,
    clientIdMask: saved ? '1234...com' : null,
    hasClientSecret: saved,
  );

  @override
  Future<CustomOAuthAppSummary> saveCustomOAuthApp({
    required String provider,
    required String clientId,
    String? clientSecret,
  }) async {
    puts.add((clientId, clientSecret));
    saved = true;
    return getCustomOAuthAppSummary(provider);
  }
}

EngineAccountStatus _account({required bool signedIn}) => EngineAccountStatus(
  vaultOpen: true,
  signedIn: signedIn,
  email: signedIn ? 'me@example.com' : '',
  emailVerified: signedIn,
  bundleOpen: signedIn,
  setupPending: false,
  mfaPending: false,
  recoveryKeyUnconfirmed: false,
);

Future<ProviderContainer> _pumpConnect(
  WidgetTester tester,
  _TestConnectController Function() create, {
  ConnectScreen screen = const ConnectScreen(),
  bool signedIn = false,
  _OwnAppClient? ownApps,
}) async {
  final container = ProviderContainer(
    overrides: [
      connectControllerProvider.overrideWith(create),
      engineAccountStatusProvider.overrideWith(
        (ref) async => _account(signedIn: signedIn),
      ),
      syncClientServiceProvider.overrideWithValue(ownApps ?? _OwnAppClient()),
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
        home: screen,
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

Future<void> _openGoogleSheet(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(500, 1200);
  addTearDown(tester.view.reset);
  await tester.tap(find.text('Google Drive'));
  await tester.pumpAndSettle();
}

Future<void> _chooseOwnApp(WidgetTester tester) async {
  await tester.tap(find.text('Syncter’s app'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('My own app').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an own app asks for a Syncter account first', (tester) async {
    final controller = _TestConnectController();
    await _pumpConnect(tester, () => controller);
    await _openGoogleSheet(tester);
    expect(find.textContaining('only the files it makes'), findsOneWidget);
    await _chooseOwnApp(tester);

    expect(find.text('SIGN IN TO SYNCTER'), findsOneWidget);
    expect(find.text('SIGN IN'), findsNothing);
    expect(find.text('Client ID'), findsNothing);
  });

  testWidgets('an own app shows its addresses and needs an ID and a secret', (
    tester,
  ) async {
    final controller = _TestConnectController();
    final client = _OwnAppClient();
    await _pumpConnect(
      tester,
      () => controller,
      signedIn: true,
      ownApps: client,
    );
    await _openGoogleSheet(tester);
    await _chooseOwnApp(tester);
    expect(find.text('http://localhost:8080/oauth/callback'), findsOneWidget);
    expect(find.text('http://localhost:18080/oauth/callback'), findsOneWidget);

    // Nothing entered must not quietly sign in with Syncter's app.
    await tester.tap(find.text('SIGN IN'));
    await tester.pump();
    expect(find.text('Enter the client ID of your app'), findsOneWidget);
    expect(controller.startOAuthCalls, 0);

    await tester.enterText(find.byType(EditableText).at(0), 'my-id');
    await tester.pumpAndSettle(const Duration(seconds: 6));
    await tester.tap(find.text('SIGN IN'));
    await tester.pump();
    expect(find.text('Enter the client secret of your app'), findsOneWidget);
    expect(client.puts, isEmpty);

    await tester.enterText(find.byType(EditableText).at(1), 'my-secret');
    await tester.pumpAndSettle(const Duration(seconds: 6));
    await tester.tap(find.text('SIGN IN'));
    await tester.pumpAndSettle();
    expect(client.puts, [('my-id', 'my-secret')]);
    expect(controller.ownApps, [true]);
  });

  testWidgets('a saved own app is chosen and used without typing it again', (
    tester,
  ) async {
    final controller = _TestConnectController();
    final client = _OwnAppClient(saved: true);
    await _pumpConnect(
      tester,
      () => controller,
      signedIn: true,
      ownApps: client,
    );
    await _openGoogleSheet(tester);
    expect(find.text('Saved: 1234...com'), findsOneWidget);
    await tester.tap(find.text('SIGN IN'));
    await tester.pumpAndSettle();
    expect(client.puts, isEmpty);
    expect(controller.ownApps, [true]);
  });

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
      find.text('This storage is ready. Next, choose where the backup goes.'),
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
    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Save the connection'), findsOneWidget);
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
    final controller = container.read(
      connectControllerProvider.notifier,
    ) as _TestConnectController;
    expect(controller.staticCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R2 asks for its endpoint and keys', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final container = await _pumpConnect(tester, _TestConnectController.new);
    await tester.tap(find.text('Cloudflare R2'));
    await tester.pumpAndSettle();
    await _type(tester, 'url', 'https://acc1.r2.cloudflarestorage.com/photos');
    await _type(tester, 'access-key', 'AK');
    await _type(tester, 'secret-key', 'SK');
    await tester.tap(find.text('SAVE CONNECTION'));
    await tester.pumpAndSettle();

    expect(_controller(container).staticConfigs.single, {
      'type': 's3',
      'provider': 'Cloudflare',
      'access_key_id': 'AK',
      'secret_access_key': 'SK',
      'endpoint': 'https://acc1.r2.cloudflarestorage.com',
      'region': 'auto',
      'no_check_bucket': 'true',
    });
  });

  testWidgets('a backup on a server reconnects with the form filled in', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Work',
      path: 'backups',
      type: 'rclone',
      remoteName: 'nas-1',
      rcloneConfig:
          '{"type":"sftp","host":"nas.local","port":"2222","user":"alex"}',
    );
    final container = await _pumpConnect(
      tester,
      _TestConnectController.new,
      screen: const ConnectScreen(reconnectRepository: backup),
    );

    expect(find.text('Reconnect SFTP'), findsOneWidget);
    expect(find.text('Sign in again to use “Work”.'), findsOneWidget);
    expect(find.text('nas.local'), findsOneWidget);
    expect(find.text('2222'), findsOneWidget);
    await _type(tester, 'password', 'new password');
    await tester.ensureVisible(find.text('RECONNECT'));
    await tester.tap(find.text('RECONNECT'));
    await tester.pump();

    final controller = _controller(container);
    expect(controller.reconnects, [backup]);
    expect(controller.staticConfigs.single['pass'], 'new password');
    expect(controller.startOAuthCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a backup on a cloud drive reconnects in the browser at once', (
    tester,
  ) async {
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Photos',
      path: 'restic-backups',
      type: 'rclone',
      remoteName: 'drive-1',
      rcloneConfig: '{"type":"drive"}',
    );
    final container = await _pumpConnect(
      tester,
      _TestConnectController.new,
      screen: const ConnectScreen(reconnectRepository: backup),
    );

    final controller = _controller(container);
    expect(controller.startOAuthCalls, 1);
    expect(controller.reconnects, [backup]);
  });

  testWidgets('a web sign-in that came back is finished once', (tester) async {
    final answer = Uri.parse('https://app.example.test/?code=c&state=s');
    final container = await _pumpConnect(
      tester,
      _TestConnectController.new,
      screen: ConnectScreen(webReturn: answer),
    );
    await tester.pump();

    expect(_controller(container).webAnswers, [answer]);
  });
}

_TestConnectController _controller(ProviderContainer container) =>
    container.read(connectControllerProvider.notifier)
        as _TestConnectController;

Future<void> _type(WidgetTester tester, String field, String text) async {
  final target = find.byKey(AppTestKeys.connectionField(field));
  await tester.ensureVisible(target);
  await tester.enterText(target, text);
}
