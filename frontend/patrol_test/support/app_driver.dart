import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';

const targetTimeout = Duration(minutes: 3);

/// Adds failure artifacts around a complete Patrol actual-app journey.
///
/// Patrol already records every native/Flutter action. This wrapper adds the
/// missing app-side context: visible text, a framework exception (if one is
/// pending), and a stack trace. The host runner captures an Android screenshot
/// and logcat excerpt when Patrol exits unsuccessfully.
Future<void> runObservedPatrolJourney(
  PatrolIntegrationTester $,
  String name,
  Future<void> Function() body,
) async {
  $.log('[PatrolDiagnostics] start=$name');
  try {
    await body();
    final frameworkError = $.tester.takeException();
    if (frameworkError != null) {
      throw TestFailure('Flutter reported an exception: $frameworkError');
    }
    $.log('[PatrolDiagnostics] completed=$name');
  } catch (error, stackTrace) {
    final visibleText = _visibleTextSnapshot($);
    $.log('[PatrolDiagnostics] failure=$name error=$error');
    $.log('[PatrolDiagnostics] visibleText=$visibleText');
    $.log('[PatrolDiagnostics] stackTrace=$stackTrace');
    rethrow;
  }
}

String _visibleTextSnapshot(PatrolIntegrationTester $) {
  final values = <String>{};
  for (final widget in $.tester.widgetList<Text>(find.byType(Text))) {
    final value = (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
    if (value.isNotEmpty) values.add(value);
  }
  return values.take(40).join(' | ');
}

/// Resolves Android's native permission prompt when it is requested lazily.
///
/// The notification plugin initializes after the first Flutter frame on some
/// emulator images.  A one-time check during [launchSyncter] therefore races
/// the app and can leave the prompt over a later button (the Flutter finder
/// still reports the button as tappable, but Android consumes the tap).  Keep
/// this helper at the shared-driver boundary and call it before/after actions
/// that can cross that initialization boundary.
Future<bool> resolveNativePermissionPrompt(
  PatrolIntegrationTester $, {
  int attempts = 3,
}) async {
  for (var attempt = 0; attempt < attempts; attempt++) {
    if (await $.platform.mobile.isPermissionDialogVisible(
      timeout: const Duration(milliseconds: 500),
    )) {
      await $.platform.mobile.grantPermissionWhenInUse();
      await $.pumpAndSettle();
      return true;
    }

    if (attempt + 1 < attempts) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  return false;
}

/// Resolves a clean emulator's Chrome first-run screen before OAuth assertions.
///
/// Starting Chrome with intent extras is image/version dependent. Probe the
/// native hierarchy instead so a hermetic emulator and an already-configured
/// developer device both follow the same bounded path.
Future<void> prepareOAuthBrowser(
  PatrolIntegrationTester $, {
  required Selector expected,
}) async {
  final continueWithoutAccount = Selector(text: 'Use without an account');
  final declineNotifications = Selector(text: 'No thanks');
  for (var attempt = 0; attempt < 20; attempt++) {
    final expectedViews = await $.platform.android.getNativeViews(
      expected.android,
    );
    if (expectedViews.roots.isNotEmpty) return;

    final firstRunViews = await $.platform.android.getNativeViews(
      continueWithoutAccount.android,
    );
    if (firstRunViews.roots.isNotEmpty) {
      $.log('[PatrolDiagnostics] resolving Chrome first-run screen');
      await $.platform.android.tap(continueWithoutAccount.android);
    }

    final notificationViews = await $.platform.android.getNativeViews(
      declineNotifications.android,
    );
    if (notificationViews.roots.isNotEmpty) {
      $.log('[PatrolDiagnostics] declining Chrome notification onboarding');
      await $.platform.android.tap(declineNotifications.android);
    }

    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

Future<void> launchSyncter(PatrolIntegrationTester $) async {
  await $.pumpWidgetAndSettle(const ProviderScope(child: MyApp()));

  // Notification initialization happens asynchronously during app startup.
  // Resolve its native prompt before the journey starts so it cannot consume
  // an otherwise-valid Flutter tap later in the flow.
  await resolveNativePermissionPrompt($, attempts: 10);

  await $('Connect').waitUntilVisible(timeout: const Duration(seconds: 30));
}

Future<void> enterAppText(
  PatrolIntegrationTester $,
  Object finder,
  String value,
) async {
  await $(finder).scrollTo().enterText(value);
}

Future<void> signUpTestAccount(PatrolIntegrationTester $) async {
  final suffix = DateTime.now().microsecondsSinceEpoch;
  await $(AppTestKeys.account).tap();
  await $(AppTestKeys.loginToggleMode).tap();
  await enterAppText($, AppTestKeys.loginName, 'Patrol Test');
  await enterAppText(
    $,
    AppTestKeys.loginEmail,
    'patrol-$suffix@syncter.invalid',
  );
  await enterAppText($, AppTestKeys.loginPassword, 'patrol-password-123');
  await $(AppTestKeys.loginSubmit).tap();
  await $(
    AppTestKeys.addRepository,
  ).waitUntilVisible(timeout: const Duration(seconds: 30));
}

Future<void> openProvider(PatrolIntegrationTester $, String provider) async {
  await tapAppAction($, AppTestKeys.provider(provider));
}

Future<void> submitConnection(PatrolIntegrationTester $) async {
  await tapAppAction($, AppTestKeys.connectionSubmit);
}

/// Taps a Flutter action while accounting for a native prompt that may be
/// posted in the same frame. If Android consumed the first tap, the action is
/// still present after the prompt is dismissed and is safely retried.
Future<void> tapAppAction(
  PatrolIntegrationTester $,
  Object finder, {
  int attempts = 4,
}) async {
  await resolveNativePermissionPrompt($, attempts: attempts);
  final action = $(finder).scrollTo();
  await action.tap();
  final promptResolved = await resolveNativePermissionPrompt(
    $,
    attempts: attempts * 2,
  );
  if (promptResolved && $(finder).exists) {
    await $(finder).scrollTo().tap();
  }
}

Future<void> createRepository(
  PatrolIntegrationTester $, {
  required String path,
}) async {
  await $(
    AppTestKeys.repositoryPath,
  ).waitUntilVisible(timeout: const Duration(seconds: 30));
  await resolveNativePermissionPrompt($, attempts: 4);
  await enterAppText($, AppTestKeys.repositoryPath, path);
  await enterAppText(
    $,
    AppTestKeys.repositoryPassword,
    'target-backed-password-123',
  );
  // The prompt can be posted while the fields are being filled, so resolve it
  // immediately before the native tap as well as after repository setup starts.
  await tapAppAction($, AppTestKeys.repositoryCreate);

  // Android 13+ asks for notification permission the first time repository
  // setup initializes backup notifications. This is a native dialog, so a
  // Flutter finder cannot see or dismiss it.
  await resolveNativePermissionPrompt($, attempts: 8);

  await $('Repositories').waitUntilVisible(timeout: targetTimeout);
}
