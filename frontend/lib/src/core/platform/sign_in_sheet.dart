import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('org.syncter/sign_in_sheet');

/// Whether a sign-in page opens in a sheet over the app. Apple does not want an
/// iPhone app to send people to the browser for it. Other systems open their
/// browser.
bool get hasSignInSheet =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Shows [url] until the page goes to a `syncter://` address, which is the
/// answer. Null means that the sheet was closed before.
Future<Uri?> openSignInSheet(String url) async {
  final answer = await _channel.invokeMethod<String>('open', url);
  return answer == null ? null : Uri.parse(answer);
}

/// Closes the sheet if it is open, which ends [openSignInSheet] with null.
Future<void> closeSignInSheet() => _channel.invokeMethod<void>('close');
