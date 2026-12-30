import 'package:flutter/foundation.dart';

import '../../../core/platform_detection.dart';
import 'passkey_platform_base.dart';
import 'passkey_platform_browser.dart';
import 'passkey_platform_linux.dart';
import 'passkey_platform_system.dart';
import 'passkey_platform_windows.dart';

/// Phones, the Mac and Windows have a prompt. Linux uses a security key that is
/// plugged in, else the browser. The Mac uses the browser where its prompt cannot
/// answer: with a server of your own, and in an app you built yourself. So does an
/// old Windows. [server] is the address of the Syncter server.
PasskeyPlatform createPasskeyPlatform(Future<String> Function() server) {
  if (isPhonePlatform()) return const SystemPasskeyPlatform();
  final browser = BrowserPasskeyPlatform(server);
  return switch (defaultTargetPlatform) {
    TargetPlatform.macOS => SystemPasskeyPlatform(browser: browser),
    TargetPlatform.windows => WindowsPasskeyPlatform(browser),
    _ => LinuxPasskeyPlatform(browser),
  };
}
