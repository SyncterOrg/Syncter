import 'dart:async';
import 'dart:io';

abstract class OAuthLoopbackServer {
  int get port;

  Future<void> close();
}

typedef OAuthLoopbackCallback = Future<void> Function(Uri uri);

Future<OAuthLoopbackServer> startOAuthLoopbackServer({
  required String callbackPath,
  required OAuthLoopbackCallback onCallback,
}) {
  return _IoOAuthLoopbackServer.bind(
    callbackPath: callbackPath,
    onCallback: onCallback,
  );
}

class _IoOAuthLoopbackServer implements OAuthLoopbackServer {
  _IoOAuthLoopbackServer._(this._server);

  final HttpServer _server;
  StreamSubscription<HttpRequest>? _subscription;

  @override
  int get port => _server.port;

  static Future<_IoOAuthLoopbackServer> bind({
    required String callbackPath,
    required OAuthLoopbackCallback onCallback,
  }) async {
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );
    final instance = _IoOAuthLoopbackServer._(server);
    instance._subscription = server.listen((request) async {
      final uri = request.uri;
      if (uri.path != callbackPath) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..headers.contentType = ContentType.html
          ..write('<html><body>Not found.</body></html>');
        await request.response.close();
        return;
      }

      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(
          '<html><body>You can close this window and return to the app.</body></html>',
        );
      await request.response.close();

      await instance.close();
      unawaited(onCallback(uri));
    });
    return instance;
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    _subscription = null;
    await _server.close(force: true);
  }
}
