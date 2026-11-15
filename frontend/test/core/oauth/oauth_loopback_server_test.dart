import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/oauth/oauth_constants.dart';
import 'package:syncter/src/core/oauth/oauth_loopback_server.dart';

void main() {
  group('OAuth loopback server', () {
    test('binds one of the registered provider ports', () async {
      final port = await _freePort();
      final server = await startOAuthLoopbackServer(
        callbackPath: OAuthConstants.localhostCallbackPath,
        preferredPorts: <int>[port],
        allowFallbackPort: false,
        onCallback: (_) async {},
      );
      addTearDown(server.close);

      expect(server.port, port);
    });

    test('fails when every preferred port is busy', () async {
      final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(blocker.close);

      await expectLater(
        startOAuthLoopbackServer(
          callbackPath: OAuthConstants.localhostCallbackPath,
          preferredPorts: <int>[blocker.port],
          allowFallbackPort: false,
          onCallback: (_) async {},
        ),
        throwsA(isA<SocketException>()),
      );
    });

    test(
      'serves the callback over IPv4 and ignores favicon requests',
      () async {
        final completer = Completer<Uri>();
        final server = await startOAuthLoopbackServer(
          callbackPath: OAuthConstants.localhostCallbackPath,
          onCallback: (uri) async => completer.complete(uri),
        );
        addTearDown(server.close);
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final favicon = await client.get(
          InternetAddress.loopbackIPv4.address,
          server.port,
          '/favicon.ico',
        );
        final faviconResponse = await favicon.close();
        await faviconResponse.drain<void>();
        expect(faviconResponse.statusCode, HttpStatus.notFound);

        final callback = await client.get(
          InternetAddress.loopbackIPv4.address,
          server.port,
          '${OAuthConstants.localhostCallbackPath}?code=abc&state=xyz',
        );
        final callbackResponse = await callback.close();
        await callbackResponse.drain<void>();
        expect(callbackResponse.statusCode, HttpStatus.ok);

        final uri = await completer.future.timeout(const Duration(seconds: 5));
        expect(uri.path, OAuthConstants.localhostCallbackPath);
        expect(uri.queryParameters['code'], 'abc');
        expect(uri.queryParameters['state'], 'xyz');
      },
    );

    test('serves the callback over IPv6 loopback when available', () async {
      final completer = Completer<Uri>();
      final server = await startOAuthLoopbackServer(
        callbackPath: OAuthConstants.localhostCallbackPath,
        onCallback: (uri) async => completer.complete(uri),
      );
      addTearDown(server.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      try {
        final request = await client.get(
          '::1',
          server.port,
          '${OAuthConstants.localhostCallbackPath}?code=abc&state=xyz',
        );
        final response = await request.close();
        await response.drain<void>();
        expect(response.statusCode, HttpStatus.ok);
        final uri = await completer.future.timeout(const Duration(seconds: 5));
        expect(uri.queryParameters['code'], 'abc');
      } on SocketException {
        // IPv6 loopback is disabled on this host; the IPv4 test covers it.
      }
    });

    test('provider port map matches the registered OAuth redirect URIs', () {
      expect(OAuthConstants.loopbackPortsForProvider('google'), <int>[
        8080,
        18080,
      ]);
      expect(OAuthConstants.loopbackPortsForProvider('dropbox'), <int>[
        17000,
        17001,
        17002,
      ]);
      expect(OAuthConstants.loopbackPortsForProvider('onedrive'), isEmpty);
      expect(OAuthConstants.requiresRegisteredLoopbackPort('google'), isTrue);
      expect(OAuthConstants.requiresRegisteredLoopbackPort('dropbox'), isFalse);
      expect(
        OAuthConstants.requiresRegisteredLoopbackPort('onedrive'),
        isFalse,
      );
    });

    test('web redirect URI strips query, fragment, and empty delimiters', () {
      expect(
        OAuthConstants.webRedirectUriFrom(
          Uri.parse('https://api.syncter.com/?code=abc#fragment'),
        ),
        'https://api.syncter.com/',
      );
      expect(
        OAuthConstants.webRedirectUriFrom(
          Uri.parse('http://localhost:8090/app?code=abc#fragment'),
        ),
        'http://localhost:8090/app',
      );
      expect(
        OAuthConstants.webRedirectUriFrom(Uri.parse('https://api.syncter.com')),
        'https://api.syncter.com/',
      );
    });
  });
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}
