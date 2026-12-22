import 'dart:async';
import 'dart:io';

abstract class OAuthLoopbackServer {
  int get port;

  Future<void> close();
}

typedef OAuthLoopbackCallback = Future<void> Function(Uri uri);

/// Listens on this computer for the browser's answer: the callback path with a
/// `code` or an `error`. Anything else that reaches the address is not an
/// answer and changes nothing.
///
/// It stops after the first answer. With [keepListening] it goes on until
/// [OAuthLoopbackServer.close], for a sign-in that lets the person try again in
/// the browser.
Future<OAuthLoopbackServer> startOAuthLoopbackServer({
  required String callbackPath,
  required OAuthLoopbackCallback onCallback,
  List<int> preferredPorts = const <int>[],
  bool allowFallbackPort = true,
  bool keepListening = false,
}) {
  return _IoOAuthLoopbackServer.bind(
    callbackPath: callbackPath,
    onCallback: onCallback,
    preferredPorts: preferredPorts,
    allowFallbackPort: allowFallbackPort,
    keepListening: keepListening,
  );
}

class _IoOAuthLoopbackServer implements OAuthLoopbackServer {
  _IoOAuthLoopbackServer._(this._servers, {required this.keepListening})
    : _port = _servers.first.port;

  final List<HttpServer> _servers;
  final List<StreamSubscription<HttpRequest>> _subscriptions =
      <StreamSubscription<HttpRequest>>[];
  final int _port;
  final bool keepListening;
  bool _closed = false;

  @override
  int get port => _port;

  static Future<_IoOAuthLoopbackServer> bind({
    required String callbackPath,
    required OAuthLoopbackCallback onCallback,
    required List<int> preferredPorts,
    required bool allowFallbackPort,
    required bool keepListening,
  }) async {
    final candidates = <int>[
      for (final port in preferredPorts)
        if (port > 0) port,
      if (allowFallbackPort) 0,
    ];
    if (candidates.isEmpty) {
      throw SocketException('No OAuth loopback ports are configured.');
    }

    Object? lastError;
    for (final candidate in candidates) {
      final servers = <HttpServer>[];
      try {
        final ipv4 = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          candidate,
        );
        servers.add(ipv4);

        // Browsers may resolve "localhost" to ::1. Bind the same port on IPv6
        // as well so the callback works regardless of address-family order.
        // Some platforms disable IPv6 loopback; IPv4 alone is still valid.
        try {
          final ipv6 = await HttpServer.bind(
            InternetAddress.loopbackIPv6,
            ipv4.port,
            v6Only: true,
          );
          servers.add(ipv6);
        } on SocketException {
          // IPv6 loopback unavailable; keep the IPv4 listener.
        }

        final instance = _IoOAuthLoopbackServer._(
          servers,
          keepListening: keepListening,
        );
        instance._listen(callbackPath, onCallback);
        return instance;
      } on SocketException catch (error) {
        lastError = error;
        for (final server in servers) {
          await server.close(force: true);
        }
      }
    }

    final osError = lastError is SocketException ? lastError.osError : null;
    throw SocketException(
      'No OAuth loopback port available (tried ${candidates.join(', ')}).',
      osError: osError,
    );
  }

  void _listen(String callbackPath, OAuthLoopbackCallback onCallback) {
    for (final server in _servers) {
      _subscriptions.add(
        server.listen((request) => _handle(request, callbackPath, onCallback)),
      );
    }
  }

  Future<void> _handle(
    HttpRequest request,
    String callbackPath,
    OAuthLoopbackCallback onCallback,
  ) async {
    if (_closed) {
      request.response
        ..statusCode = HttpStatus.serviceUnavailable
        ..write(
          '<html><body>This sign-in window has already completed.</body></html>',
        );
      await request.response.close();
      return;
    }

    final uri = request.uri;
    final answered =
        uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (uri.path != callbackPath || !answered) {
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

    if (!keepListening) await close();
    unawaited(onCallback(uri));
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    for (final server in _servers) {
      await server.close(force: true);
    }
    _servers.clear();
  }
}
