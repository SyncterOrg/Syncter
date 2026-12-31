/// Public Syncter links the app opens in the browser.
class AppLinks {
  AppLinks._();

  /// "How it works" under Never back up / Never sync. The
  /// trailing slash is the URL the static site serves.
  static const ignoreRules = 'https://syncter.com/docs/guide/ignore-rules/';

  /// "How to make one" beside "My own app" of a cloud storage.
  static const ownStorageApp =
      'https://syncter.com/docs/guide/own-storage-app/';

  /// "Privacy policy" in Settings. Apple and Google want it in the app.
  static const privacyPolicy = 'https://syncter.com/privacy/';
}
