import '../../../core/platform_detection.dart';
import 'passkey_platform_base.dart';
import 'passkey_platform_phone.dart';

/// Phones have a prompt. Computers have none yet.
PasskeyPlatform createPasskeyPlatform() => isPhonePlatform()
    ? const PhonePasskeyPlatform()
    : const UnsupportedPasskeyPlatform();
