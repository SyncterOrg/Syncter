import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/core/oauth/oauth_constants.dart';
import 'package:syncter/src/features/account/application/browser_sign_in_controller.dart';
import 'package:syncter/src/features/account/data/browser_sign_in_transport_io.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';

/// Fake engine for the browser sign-in exports. [finish] answers the finish
/// call; [status] answers the status read.
class _Engine {
  final List<String> providers = const ['google', 'company'];
  Map<String, dynamic>? finish;
  Map<String, dynamic> status = {
    'vaultOpen': true,
    'signedIn': false,
    'emailVerified': true,
  };
  bool unlockOpens = true;
  bool providersFail = false;
  final List<(String, Map<String, dynamic>)> calls = [];

  List<String> exports() => [for (final c in calls) c.$1];

  Map<String, dynamic>? input(String export) {
    for (final c in calls.reversed) {
      if (c.$1 == export) return c.$2;
    }
    return null;
  }

  int count(String export) => exports().where((e) => e == export).length;

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    calls.add((export, Map<String, dynamic>.of(input)));
    switch (export) {
      case 'AccountBrowserProviders':
        if (providersFail) throw StateError('offline');
        return {
          'success': true,
          'data': {'providers': providers},
        };
      case 'AccountBrowserSignInStart':
        return {
          'success': true,
          'data': {
            'authorizationUrl': 'https://provider.test/auth?state=s1',
            'expiresIn': 600,
          },
        };
      case 'AccountBrowserSignInCancel':
        return {
          'success': true,
          'data': {'success': true},
        };
      case 'AccountBrowserSignInFinish':
        return finish ??
            {
              'success': true,
              'data': {'bundleOpen': true, 'backupsMoved': 0},
            };
      case 'AccountStatus':
        return {'success': true, 'data': status};
      case 'AccountUnlock':
        return {
          'success': true,
          'data': {'bundleOpen': unlockOpens},
        };
    }
    return {'success': true, 'data': <String, dynamic>{}};
  }
}

/// Fake transport: records the open and close calls and keeps the answer
/// callback, so a test can send the browser's answer when it wants.
class _Transport implements BrowserSignInTransport {
  void Function(Uri answer)? onAnswer;
  bool openResult = true;
  int closed = 0;
  final List<String> opened = [];
  int taps = 0;

  @override
  Object? beginTap() {
    taps++;
    return 'window';
  }

  @override
  Future<String> listen(void Function(Uri answer) answer) async {
    onAnswer = answer;
    return 'http://127.0.0.1:4321/callback';
  }

  @override
  Future<bool> open(String url, Object? handle) async {
    opened.add(url);
    return openResult;
  }

  @override
  Future<void> close() async {
    closed++;
  }

  void send(String query) => onAnswer!(Uri(query: query));
}

BrowserSignInController _controller(
  _Engine engine,
  BrowserSignInTransport transport,
) {
  final account = EngineAccount(
    serverUrl: () async => 'https://server.test',
    platform: 'macos',
    call: engine.call,
  );
  return BrowserSignInController(account: account, transport: transport);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('browser sign-in controller', () {
    test(
      'a code answer finishes the sign-in and returns its outcome',
      () async {
        final engine = _Engine();
        final transport = _Transport();
        final controller = _controller(engine, transport);

        final pending = controller.start(method: 'google');
        await Future<void>.delayed(Duration.zero);
        expect(controller.phase, BrowserSignInPhase.waiting);
        expect(transport.opened.single, 'https://provider.test/auth?state=s1');
        expect(
          engine.input('AccountBrowserSignInStart')!['returnTo'],
          'http://127.0.0.1:4321/callback',
        );

        transport.send('code=one-time-code');
        final outcome = await pending;
        expect(outcome!.step.bundleOpen, isTrue);
        expect(engine.input('AccountBrowserSignInFinish'), {
          'code': 'one-time-code',
        });
        expect(controller.phase, BrowserSignInPhase.idle);
        expect(transport.closed, greaterThan(0));
      },
    );

    test(
      'cancel forgets the sign-in in the engine and completes with null',
      () async {
        final engine = _Engine();
        final transport = _Transport();
        final controller = _controller(engine, transport);

        final pending = controller.start(method: 'google');
        await Future<void>.delayed(Duration.zero);
        await controller.cancel();

        expect(await pending, isNull);
        expect(engine.count('AccountBrowserSignInCancel'), 1);
        expect(controller.phase, BrowserSignInPhase.idle);
      },
    );

    test('a second try works after a cancelled and a failed one', () async {
      final engine = _Engine();
      final transport = _Transport();
      final controller = _controller(engine, transport);

      final cancelled = controller.start(method: 'google');
      await Future<void>.delayed(Duration.zero);
      await controller.cancel();
      expect(await cancelled, isNull);

      engine.finish = {
        'success': false,
        'code': 'sso_expired',
        'error': 'This sign-in expired. Start again.',
      };
      final failed = controller.start(method: 'google');
      final failure = expectLater(failed, throwsA(isA<FfiException>()));
      await Future<void>.delayed(Duration.zero);
      transport.send('error=sso_expired');
      await failure;

      engine.finish = null;
      final again = controller.start(method: 'github');
      await Future<void>.delayed(Duration.zero);
      transport.send('code=one-time-code');
      expect((await again)!.step.bundleOpen, isTrue);
    });

    test('a newer try ends the one that still waits', () async {
      final engine = _Engine();
      final transport = _Transport();
      final controller = _controller(engine, transport);

      final first = controller.start(method: 'google');
      await Future<void>.delayed(Duration.zero);
      final second = controller.start(method: 'github');
      expect(await first, isNull);
      await Future<void>.delayed(Duration.zero);
      transport.send('code=one-time-code');
      expect((await second)!.step.bundleOpen, isTrue);
    });

    test('a late answer after cancel is ignored', () async {
      final engine = _Engine();
      final transport = _Transport();
      final controller = _controller(engine, transport);

      final pending = controller.start(method: 'google');
      await Future<void>.delayed(Duration.zero);
      await controller.cancel();
      await pending;
      transport.send('code=late');
      await Future<void>.delayed(Duration.zero);

      expect(engine.count('AccountBrowserSignInFinish'), 0);
    });

    test('an answer with no sign-in in progress is ignored', () async {
      final engine = _Engine();
      final transport = _Transport();
      final controller = _controller(engine, transport);

      // Nothing started: the transport has no callback yet, so start first and
      // cancel, then send an answer to the old callback.
      final first = controller.start(method: 'google');
      await Future<void>.delayed(Duration.zero);
      final stale = transport.onAnswer!;
      await controller.cancel();
      await first;
      stale(Uri(query: 'code=stale'));
      await Future<void>.delayed(Duration.zero);

      expect(engine.count('AccountBrowserSignInFinish'), 0);
      expect(controller.phase, BrowserSignInPhase.idle);
    });

    test('a browser error ends the sign-in with the engine text', () async {
      final engine = _Engine()
        ..finish = {
          'success': false,
          'code': 'sso_expired',
          'error': 'This sign-in expired. Start again.',
        };
      final transport = _Transport();
      final controller = _controller(engine, transport);

      final pending = controller.start(method: 'company', email: 'a@corp.test');
      await Future<void>.delayed(Duration.zero);
      transport.send('error=sso_expired');

      await expectLater(
        pending,
        throwsA(
          isA<FfiException>().having(
            (e) => e.message,
            'message',
            'This sign-in expired. Start again.',
          ),
        ),
      );
      expect(controller.phase, BrowserSignInPhase.idle);
      expect(engine.input('AccountBrowserSignInFinish'), {
        'error': 'sso_expired',
      });
    });

    test('company sign-in with no email is refused before any call', () async {
      final engine = _Engine();
      final transport = _Transport();
      final controller = _controller(engine, transport);

      await expectLater(
        controller.start(method: 'company', email: '  '),
        throwsA(
          isA<FfiException>().having(
            (e) => e.message,
            'message',
            'Enter your work email.',
          ),
        ),
      );
      expect(engine.exports(), isEmpty);
    });

    test(
      'a refused finish that keeps the sign-in open stays waiting',
      () async {
        final engine = _Engine()
          ..finish = {
            'success': false,
            'code': 'sso_state_invalid',
            'error': 'This sign-in is unknown or already used.',
          };
        final transport = _Transport();
        final controller = _controller(engine, transport);

        final pending = controller.start(
          method: 'company',
          email: 'a@corp.test',
        );
        await Future<void>.delayed(Duration.zero);
        transport.send('code=wrong');
        await Future<void>.delayed(Duration.zero);

        expect(controller.phase, BrowserSignInPhase.waiting);
        expect(
          controller.notice.value,
          'This sign-in is unknown or already used.',
        );

        // The right answer still completes it.
        engine.finish = null;
        transport.send('code=right');
        expect((await pending)!.step.bundleOpen, isTrue);
      },
    );

    test(
      'a failed finish that left the device signed in unlocks once',
      () async {
        final engine = _Engine()
          ..finish = {'success': false, 'code': 'network_error', 'error': 'x'}
          ..status = {
            'vaultOpen': true,
            'signedIn': true,
            'emailVerified': true,
          };
        final transport = _Transport();
        final controller = _controller(engine, transport);

        final pending = controller.start(method: 'google');
        await Future<void>.delayed(Duration.zero);
        transport.send('code=c');
        final outcome = await pending;

        expect(engine.count('AccountUnlock'), 1);
        expect(outcome!.step.bundleOpen, isTrue);
      },
    );

    test('a window the browser blocked fails with the blocked text', () async {
      final engine = _Engine();
      final transport = _Transport()..openResult = false;
      final controller = _controller(engine, transport);

      await expectLater(
        controller.start(method: 'google'),
        throwsA(
          isA<FfiException>().having(
            (e) => e.message,
            'message',
            'Your browser blocked the sign-in window. Allow it and try again.',
          ),
        ),
      );
      expect(engine.count('AccountBrowserSignInCancel'), 1);
      expect(transport.closed, greaterThan(0));
    });

    test('an unverified email asks for the email code', () async {
      final engine = _Engine()
        ..finish = {
          'success': true,
          'data': {'bundleOpen': false, 'backupsMoved': 0},
        }
        ..status = {
          'vaultOpen': true,
          'signedIn': true,
          'emailVerified': false,
        };
      final transport = _Transport();
      final controller = _controller(engine, transport);

      final pending = controller.start(method: 'microsoft');
      await Future<void>.delayed(Duration.zero);
      transport.send('code=c');
      final outcome = await pending;
      expect(outcome!.emailCodeNeeded, isTrue);
    });
  });

  group('the sign-in sheet of an iPhone', () {
    const channel = MethodChannel('org.syncter/sign_in_sheet');

    /// Signs in with a sheet that ends with [answer].
    Future<(BrowserSignInOutcome?, _Engine)> signIn(
      String? answer, {
      String? fails,
    }) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'open' ? answer : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final engine = _Engine();
      if (fails != null) {
        engine.finish = {'success': false, 'code': fails, 'error': 'x'};
      }
      final controller = _controller(engine, createBrowserSignInTransport());
      final outcome = await controller.start(method: 'apple');
      expect(controller.phase, BrowserSignInPhase.idle);
      return (outcome, engine);
    }

    test('its answer finishes the sign-in', () async {
      final (outcome, engine) = await signIn('syncter://oauth/account?code=c');
      expect(outcome!.step.bundleOpen, isTrue);
      expect(engine.input('AccountBrowserSignInFinish'), {'code': 'c'});
    });

    test('a refused answer ends the sign-in with its text', () async {
      // The sheet is gone, so there is nothing left to wait for.
      await expectLater(
        signIn('syncter://oauth/account?code=c', fails: 'network_error'),
        throwsA(isA<FfiException>()),
      );
    });

    test('closing it cancels the sign-in and shows no error', () async {
      final (outcome, engine) = await signIn(null);
      expect(outcome, isNull);
      expect(engine.count('AccountBrowserSignInCancel'), 1);
    });
  });

  group('browser answers by platform', () {
    test('the account link is not the storage link', () {
      final account = Uri.parse('syncter://oauth/account?code=a');
      final storage = Uri.parse('syncter://oauth/callback?code=b');
      expect(isBrowserSignInAnswer(account), isTrue);
      expect(isBrowserSignInAnswer(storage), isFalse);
      expect(OAuthConstants.isNativeCallback(account), isFalse);
      expect(OAuthConstants.isNativeCallback(storage), isTrue);
    });
  });
}
