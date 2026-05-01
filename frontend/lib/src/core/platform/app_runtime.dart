import 'package:flutter/foundation.dart';

enum AppVariant { native, webStandalone, webEmbedded }

final class AppRuntime {
  AppRuntime._();

  static const String _rawVariant = String.fromEnvironment(
    'APP_VARIANT',
    defaultValue: '',
  );

  static AppVariant get variant {
    if (!kIsWeb) {
      return AppVariant.native;
    }

    switch (_rawVariant.trim().toLowerCase()) {
      case 'embedded':
      case 'webembedded':
      case 'web_embedded':
        return AppVariant.webEmbedded;
      case 'standalone':
      case 'webstandalone':
      case 'web_standalone':
      default:
        return AppVariant.webStandalone;
    }
  }

  static bool get isNative => variant == AppVariant.native;

  static bool get isWeb => kIsWeb;

  static bool get isStandaloneWeb => variant == AppVariant.webStandalone;

  static bool get isEmbeddedWeb => variant == AppVariant.webEmbedded;

  static String get variantLabel {
    switch (variant) {
      case AppVariant.native:
        return 'native app';
      case AppVariant.webStandalone:
        return 'standalone web build';
      case AppVariant.webEmbedded:
        return 'embedded web build';
    }
  }
}
