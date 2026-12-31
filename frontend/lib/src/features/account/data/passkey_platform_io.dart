import '../../../core/platform_detection.dart';
import 'passkey_platform_base.dart';
import 'passkey_platform_browser.dart';
import 'passkey_platform_system.dart';

/// Phones have a prompt. Computers use the browser. [server] is the address of
/// the Syncter server.
PasskeyPlatform createPasskeyPlatform(Future<String> Function() server) =>
    isPhonePlatform()
    ? const SystemPasskeyPlatform()
    : BrowserPasskeyPlatform(server);
