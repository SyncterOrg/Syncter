import 'package:flutter/foundation.dart';

import '../../../core/platform_detection.dart';
import 'passkey_platform_base.dart';
import 'passkey_platform_browser.dart';
import 'passkey_platform_system.dart';

/// Phones and the Mac have a prompt. Windows and Linux use the browser. The Mac
/// does too where its prompt cannot answer: with a server of your own, and in an
/// app you built yourself. [server] is the address of the Syncter server.
PasskeyPlatform createPasskeyPlatform(Future<String> Function() server) {
  if (isPhonePlatform()) return const SystemPasskeyPlatform();
  final browser = BrowserPasskeyPlatform(server);
  return defaultTargetPlatform == TargetPlatform.macOS
      ? SystemPasskeyPlatform(browser: browser)
      : browser;
}
