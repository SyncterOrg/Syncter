import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'browser_restore_directory.dart';

enum AppVariant { native, webStandalone, webEmbedded }

class AppRuntimeProfile {
  final AppVariant variant;
  final bool isWeb;
  final bool isNative;
  final bool isStandaloneWeb;
  final bool isEmbeddedWeb;
  final bool supportsLocalRepositoryCreation;
  final bool supportsMachineLocalRepositories;
  final bool supportsNativeFolderSelection;
  final bool supportsBrowserFolderRestore;
  final bool supportsNativeZipExport;
  final String variantLabel;

  const AppRuntimeProfile._({
    required this.variant,
    required this.isWeb,
    required this.isNative,
    required this.isStandaloneWeb,
    required this.isEmbeddedWeb,
    required this.supportsLocalRepositoryCreation,
    required this.supportsMachineLocalRepositories,
    required this.supportsNativeFolderSelection,
    required this.supportsBrowserFolderRestore,
    required this.supportsNativeZipExport,
    required this.variantLabel,
  });

  bool get supportsBrowserRemoteRepositoryOperations => isWeb;
}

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

  static AppRuntimeProfile profileForVariant(
    AppVariant variant, {
    bool supportsBrowserRestoreDirectoriesFeature = false,
  }) {
    switch (variant) {
      case AppVariant.native:
        return const AppRuntimeProfile._(
          variant: AppVariant.native,
          isWeb: false,
          isNative: true,
          isStandaloneWeb: false,
          isEmbeddedWeb: false,
          supportsLocalRepositoryCreation: true,
          supportsMachineLocalRepositories: true,
          supportsNativeFolderSelection: true,
          supportsBrowserFolderRestore: false,
          supportsNativeZipExport: true,
          variantLabel: 'native app',
        );
      case AppVariant.webStandalone:
        return AppRuntimeProfile._(
          variant: AppVariant.webStandalone,
          isWeb: true,
          isNative: false,
          isStandaloneWeb: true,
          isEmbeddedWeb: false,
          supportsLocalRepositoryCreation: false,
          supportsMachineLocalRepositories: false,
          supportsNativeFolderSelection: false,
          supportsBrowserFolderRestore:
              supportsBrowserRestoreDirectoriesFeature,
          supportsNativeZipExport: false,
          variantLabel: 'standalone web build',
        );
      case AppVariant.webEmbedded:
        return const AppRuntimeProfile._(
          variant: AppVariant.webEmbedded,
          isWeb: true,
          isNative: false,
          isStandaloneWeb: false,
          isEmbeddedWeb: true,
          supportsLocalRepositoryCreation: false,
          supportsMachineLocalRepositories: false,
          supportsNativeFolderSelection: false,
          supportsBrowserFolderRestore: false,
          supportsNativeZipExport: false,
          variantLabel: 'embedded web build',
        );
    }
  }

  static AppRuntimeProfile get profile => profileForVariant(
    variant,
    supportsBrowserRestoreDirectoriesFeature: supportsBrowserRestoreDirectories,
  );

  static bool get isNative => profile.isNative;

  static bool get isWeb => profile.isWeb;

  static bool get isStandaloneWeb => profile.isStandaloneWeb;

  static bool get isEmbeddedWeb => profile.isEmbeddedWeb;

  static bool get supportsFileSystemAccessAPI =>
      profile.supportsBrowserFolderRestore;

  static String get variantLabel => profile.variantLabel;
}

/// The runtime capabilities the app uses. Defaults to the build's real
/// profile; tests override it to exercise the web variants.
final appRuntimeProfileProvider = Provider<AppRuntimeProfile>(
  (ref) => AppRuntime.profile,
);
