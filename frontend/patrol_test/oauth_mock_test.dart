import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';

import 'support/app_driver.dart';

void main() {
  patrolTest(
    'completes server-managed OAuth through a real browser and PKCE target',
    ($) async {
      await runObservedPatrolJourney($, 'oauth-mock-approve', () async {
        await launchSyncter($);
        await signUpTestAccount($);
        await $(AppTestKeys.addRepository).tap();
        await openProvider($, 'onedrive');
        await submitConnection($);

        final authorize = Selector(text: 'Authorize');
        await prepareOAuthBrowser($, expected: authorize);
        await $.platform.mobile.waitUntilVisible(
          authorize,
          timeout: const Duration(seconds: 30),
        );
        await $.platform.mobile.tap(authorize);

        await $(
          'Set up Microsoft OneDrive',
        ).waitUntilVisible(timeout: const Duration(minutes: 2));
        expect($('Connected to Microsoft OneDrive'), findsOneWidget);
      });
    },
    timeout: const Timeout(Duration(minutes: 4)),
    tags: const ['target', 'oauth', 'mock'],
  );

  patrolTest(
    'surfaces OAuth consent denial inside the actual app',
    ($) async {
      await runObservedPatrolJourney($, 'oauth-mock-deny', () async {
        await launchSyncter($);
        await signUpTestAccount($);
        await $(AppTestKeys.addRepository).tap();
        await openProvider($, 'onedrive');
        await submitConnection($);

        final deny = Selector(text: 'Deny');
        await prepareOAuthBrowser($, expected: deny);
        await $.platform.mobile.waitUntilVisible(
          deny,
          timeout: const Duration(seconds: 30),
        );
        await $.platform.mobile.tap(deny);

        await $(
          'Connection failed',
        ).waitUntilVisible(timeout: const Duration(minutes: 2));
        expect($('Connection failed'), findsWidgets);
      });
    },
    timeout: const Timeout(Duration(minutes: 4)),
    tags: const ['target', 'oauth', 'mock', 'denial'],
  );
}
