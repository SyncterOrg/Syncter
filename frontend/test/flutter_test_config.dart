import 'dart:async';
import 'dart:io';

/// Keeps every test on this computer: the app's default server is the live one.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  HttpOverrides.global = _ThisComputerOnly();
  await testMain();
}

class _ThisComputerOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, _, _) {
          if (!const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)) {
            throw StateError('A test wanted to reach ${uri.host}.');
          }
          return Socket.startConnect(uri.host, uri.port);
        };
}
