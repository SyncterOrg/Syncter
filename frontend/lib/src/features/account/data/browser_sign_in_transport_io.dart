import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/oauth/oauth_loopback_server.dart';
import '../application/browser_sign_in_controller.dart';

/// Desktop and command line answer through a loopback address on this
/// computer; phones answer through the app's `syncter://oauth/account` link.
/// The storage sign-ins use `syncter://oauth/callback`, so the two never take
/// each other's answer.
BrowserSignInTransport createBrowserSignInTransport() {
  return _IoBrowserSignInTransport();
}

/// True for the phone answer address, `syncter://oauth/account`. The storage
/// sign-ins use `syncter://oauth/callback`, which this never matches.
bool isBrowserSignInAnswer(Uri uri) {
  return uri.scheme == 'syncter' &&
      uri.host == 'oauth' &&
      uri.path == '/account';
}

class _IoBrowserSignInTransport implements BrowserSignInTransport {
  static const _phoneReturn = 'syncter://oauth/account';
  static const _loopbackPath = '/callback';

  final bool _phone = Platform.isAndroid || Platform.isIOS;
  OAuthLoopbackServer? _server;

  /// Goes up with each [close], so a server that starts late is not kept.
  int _closed = 0;
  StreamSubscription<Uri>? _links;

  @override
  Object? beginTap() => null;

  @override
  Future<String> listen(void Function(Uri answer) onAnswer) async {
    if (_phone) {
      _links = AppLinks().uriLinkStream.listen((uri) {
        if (isBrowserSignInAnswer(uri)) onAnswer(uri);
      });
      return _phoneReturn;
    }
    // It listens until [close]: a refused answer lets the person try again in
    // the browser, and that answer must still arrive.
    final closed = _closed;
    final server = await startOAuthLoopbackServer(
      callbackPath: _loopbackPath,
      keepListening: true,
      onCallback: (uri) async => onAnswer(uri),
    );
    if (closed == _closed) {
      _server = server;
    } else {
      await server.close();
    }
    return 'http://127.0.0.1:${server.port}$_loopbackPath';
  }

  @override
  Future<bool> open(String url, Object? handle) {
    // The address carries the sign-in state; it is never logged.
    return launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Future<void> close() async {
    _closed++;
    await _links?.cancel();
    _links = null;
    await _server?.close();
    _server = null;
  }
}
