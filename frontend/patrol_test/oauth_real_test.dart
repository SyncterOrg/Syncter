import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';

import 'support/app_driver.dart';

const _enabled = bool.fromEnvironment('SYNCTER_E2E_REAL_OAUTH');
const _syncterEmail = String.fromEnvironment('REAL_SYNCTER_EMAIL');
const _syncterPassword = String.fromEnvironment('REAL_SYNCTER_PASSWORD');
const _providerEmail = String.fromEnvironment('REAL_ONEDRIVE_EMAIL');
const _providerPassword = String.fromEnvironment('REAL_ONEDRIVE_PASSWORD');

void main() {
  patrolTest(
    'optionally signs into a real pre-authorized OneDrive test account',
    ($) async {
      await runObservedPatrolJourney($, 'oauth-real-onedrive', () async {
        _requireRealCredentials();
        await launchSyncter($);

        await $(AppTestKeys.account).tap();
        await enterAppText($, AppTestKeys.loginEmail, _syncterEmail);
        await enterAppText($, AppTestKeys.loginPassword, _syncterPassword);
        await $(AppTestKeys.loginSubmit).tap();
        await $(
          AppTestKeys.addRepository,
        ).waitUntilVisible(timeout: const Duration(seconds: 30));

        await $(AppTestKeys.addRepository).tap();
        await openProvider($, 'onedrive');
        await submitConnection($);

        final emailField = Selector(
          className: 'android.widget.EditText',
          instance: 0,
        );
        await prepareOAuthBrowser($, expected: emailField);
        await $.platform.mobile.enterText(
          emailField,
          text: _providerEmail,
          timeout: const Duration(seconds: 45),
        );
        await $.platform.mobile.tap(
          Selector(text: 'Next'),
          timeout: const Duration(seconds: 30),
        );
        await $.platform.mobile.enterText(
          emailField,
          text: _providerPassword,
          timeout: const Duration(seconds: 45),
        );
        await $.platform.mobile.tap(
          Selector(text: 'Sign in'),
          timeout: const Duration(seconds: 30),
        );

        await $(
          'Set up Microsoft OneDrive',
        ).waitUntilVisible(timeout: const Duration(minutes: 3));
        expect($('Connected to Microsoft OneDrive'), findsOneWidget);
      });
    },
    skip: !_enabled,
    timeout: const Timeout(Duration(minutes: 6)),
    tags: const ['target', 'oauth', 'real-oauth'],
  );
}

void _requireRealCredentials() {
  if (_syncterEmail.isEmpty ||
      _syncterPassword.isEmpty ||
      _providerEmail.isEmpty ||
      _providerPassword.isEmpty) {
    throw StateError(
      'Real OAuth is enabled but one or more REAL_* dart-defines are missing.',
    );
  }
}
