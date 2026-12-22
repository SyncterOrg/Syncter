import 'passkey_platform_base.dart';

/// Phone and desktop builds have no passkey prompt yet. A native passkey
/// package goes here when the app links are verified.
PasskeyPlatform createPasskeyPlatform() => const UnsupportedPasskeyPlatform();
