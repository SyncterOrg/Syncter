import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/recovery/data/recovery_api.dart';
import 'package:syncter/src/features/recovery/data/recovery_providers.dart';
import 'package:syncter/src/features/recovery/presentation/cloud_recovery_flow_screen.dart';

class _FakeRecoveryApi extends RecoveryApi {
  _FakeRecoveryApi()
    : super(baseUrl: 'https://recovery.test', tokenProvider: () async => 't');

  @override
  Future<RecoveryIssued> request(String email) async {
    return const RecoveryIssued(
      message: 'Check your email.',
      requestId: 'request-1',
      requestToken: 'token-1',
    );
  }

  @override
  Future<RecoveryVerifyResult> verifyOtp({
    required String requestId,
    required String requestToken,
    required String otp,
    required String deviceId,
  }) async {
    return RecoveryVerifyResult(
      status: 'waiting',
      executeAfter: DateTime(2026, 12, 15, 9),
    );
  }

  @override
  Future<RecoveryRequestStatus> requestStatus({
    required String requestId,
    required String requestToken,
  }) async {
    return RecoveryRequestStatus(
      status: 'waiting',
      canComplete: false,
      executeAfter: DateTime(2026, 12, 15, 9),
    );
  }
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [recoveryApiProvider.overrideWithValue(_FakeRecoveryApi())],
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: const CloudRecoveryFlowScreen(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('email step validates the email inline', (tester) async {
    await _pump(tester);

    expect(find.text('Cloud Recovery'), findsOneWidget);
    expect(
      find.text(
        'We will email an 8-digit code. If Cloud Recovery is enabled, you '
        'can then wait for the recovery key to be released.',
      ),
      findsOneWidget,
    );
    expect(find.text('Email'), findsOneWidget);

    await tester.tap(find.text('SEND CODE'));
    await tester.pump();

    expect(find.text('Enter the email on your account.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('code step accepts eight digits and shows the waiting step', (
    tester,
  ) async {
    await _pump(tester);

    await tester.enterText(
      find.byKey(const ValueKey('recovery.flow.email')),
      'alex@example.com',
    );
    await tester.tap(find.text('SEND CODE'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Code'), findsOneWidget);
    expect(
      find.text('Enter the 8-digit code sent to alex@example.com.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '4821');
    await tester.pump();
    await tester.tap(find.text('VERIFY CODE'));
    await tester.pump();

    expect(
      find.text('Enter the 8-digit code from your email.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '48219073');
    await tester.pump();
    await tester.tap(find.text('VERIFY CODE'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Recovery requested'), findsOneWidget);
    expect(
      find.textContaining('The recovery key can be released after'),
      findsOneWidget,
    );
    expect(find.text('CHECK AGAIN'), findsOneWidget);
    expect(find.text('Cancel recovery'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'code boxes show typed and pasted digits and drop one on delete',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);

      await tester.enterText(
        find.byKey(const ValueKey('recovery.flow.email')),
        'alex@example.com',
      );
      await tester.tap(find.text('SEND CODE'));
      await tester.pump();
      await tester.pump();

      // A paste replaces the whole value through the same input connection as
      // typing, so the boxes must follow the controller either way.
      await tester.enterText(find.byType(TextField), '48219073');
      await tester.pump();
      for (final digit in '48219073'.split('')) {
        expect(find.text(digit), findsOneWidget);
      }

      // Backspace sends the shorter value; the last box empties again.
      await tester.enterText(find.byType(TextField), '4821907');
      await tester.pump();
      expect(find.text('3'), findsNothing);

      // One field to the screen reader, named with its length.
      expect(find.bySemanticsLabel('Code, 8 digits'), findsOneWidget);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
