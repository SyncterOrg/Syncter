import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../application/browser_sign_in_controller.dart';

/// The web app keeps the sign-in in this page's memory, so the page must stay
/// open. The provider page runs in a window opened in the tap; it returns to
/// the app's own `account-return.html`, which hands the answer back over a
/// BroadcastChannel and closes itself.
BrowserSignInTransport createBrowserSignInTransport() {
  return _WebBrowserSignInTransport();
}

class _WebBrowserSignInTransport implements BrowserSignInTransport {
  static const _channelName = 'syncter-account-signin';
  static const _returnPage = 'account-return.html';

  web.BroadcastChannel? _channel;
  web.Window? _window;

  @override
  Object? beginTap() {
    _window = web.window.open('', '_blank');
    // The window goes on to other sites; they must not reach this page.
    _window?.opener = null;
    return _window;
  }

  @override
  Future<String> listen(void Function(Uri answer) onAnswer) async {
    final channel = web.BroadcastChannel(_channelName);
    channel.onmessage = ((web.MessageEvent event) {
      final data = event.data;
      if (data == null || !data.isA<JSString>()) return;
      // The page sends only its address query: `code=…` or `error=…`.
      onAnswer(Uri(query: (data as JSString).toDart));
    }).toJS;
    _channel = channel;
    return Uri.base.resolve(_returnPage).toString();
  }

  @override
  Future<bool> open(String url, Object? handle) async {
    final window = handle as web.Window?;
    if (window == null) return false;
    window.location.href = url;
    return true;
  }

  @override
  Future<void> close() async {
    _channel?.close();
    _channel = null;
    _window?.close();
    _window = null;
  }
}
