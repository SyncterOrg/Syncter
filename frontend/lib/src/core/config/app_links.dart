import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Where people write to the makers of Syncter.
const supportEmail = 'hello@syncter.com';

/// Public Syncter links the app opens in the browser.
class AppLinks {
  AppLinks._();

  /// Opens one of these links.
  static Future<void> open(String link) async {
    try {
      await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    } on Object catch (error) {
      debugPrint('[AppLinks] $link failed: $error');
    }
  }

  /// "How it works" under Never back up / Never sync. The
  /// trailing slash is the URL the static site serves.
  static const ignoreRules = 'https://syncter.com/docs/guide/ignore-rules/';

  /// "How to make one" beside "My own app" of a cloud storage.
  static const ownStorageApp =
      'https://syncter.com/docs/guide/own-storage-app/';

  /// "Privacy policy" in Settings. Apple and Google want it in the app.
  static const privacyPolicy = 'https://syncter.com/privacy/';

  /// "Terms of use" in Settings, at sign-up and before the first share.
  static const terms = 'https://syncter.com/terms/';
}
