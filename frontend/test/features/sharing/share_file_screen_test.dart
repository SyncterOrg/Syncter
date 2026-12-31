import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';

class _FakeSyncClientService extends SyncClientService {
  _FakeSyncClientService(AppDatabase database, this.token)
    : super(database: database);

  final String? token;

  @override
  Future<String?> getAuthToken() async => token;
}

class _FakeSharingService extends SharingService {
  _FakeSharingService(AppDatabase database, {String? token})
    : super(_FakeSyncClientService(database, token));

  bool agreed = false;

  @override
  Future<void> acceptTerms() async => agreed = true;

  @override
  Future<String?> shareFile(
    ShareSource file, {
    String? recipientEmail,
    required DateTime expiresAt,
  }) async {
    if (!agreed) {
      throw const SharingException('Agree first', code: 'terms_required');
    }
    return 'https://share.example/api/v1/shares/s1/download#key=abc';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase();

  Future<void> pumpShare(
    WidgetTester tester, {
    required String? token,
    String? initialName,
    String? initialPath,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharingServiceProvider.overrideWithValue(
            _FakeSharingService(database, token: token),
          ),
          engineAccountStatusProvider.overrideWith(
            (ref) async => EngineAccountStatus(
              vaultOpen: true,
              signedIn: token != null,
              email: token == null ? '' : 'user@example.com',
              emailVerified: true,
              bundleOpen: true,
              setupPending: false,
              mfaPending: false,
              recoveryKeyUnconfirmed: false,
            ),
          ),
        ],
        child: MaterialApp(
          home: ShareFileScreen(
            initialName: initialName,
            initialPath: initialPath,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('signed-out state asks the user to sign in to sync', (
    tester,
  ) async {
    await pumpShare(tester, token: null);
    expect(find.text('Share a file'), findsOneWidget);
    expect(find.text('Sign in to share'), findsOneWidget);
    expect(
      find.text(
        'Share links go through your Syncter sync account. '
        "Backups and recovery don't need one.",
      ),
      findsOneWidget,
    );
    expect(find.text('SIGN IN TO SYNC'), findsOneWidget);
  });

  testWidgets('form shows the file row, select fields and Create share', (
    tester,
  ) async {
    await pumpShare(
      tester,
      token: 'token',
      initialName: 'IMG_2041.HEIC',
      initialPath: '/photos/IMG_2041.HEIC',
    );

    expect(find.text('Share a file'), findsOneWidget);
    expect(find.text('IMG_2041.HEIC'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Share with'), findsOneWidget);
    expect(find.text('Link expires'), findsOneWidget);
    expect(find.text('CREATE SHARE'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Anyone with the link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Syncter account').last);
    await tester.pumpAndSettle();

    expect(find.text('Recipient email'), findsOneWidget);
    expect(find.text('name@example.com'), findsOneWidget);
  });

  testWidgets('Create share without a file shows the inline error', (
    tester,
  ) async {
    await pumpShare(tester, token: 'token');
    await tester.tap(find.text('CREATE SHARE'));
    await tester.pump();
    expect(find.text('Choose a file.'), findsOneWidget);
  });

  testWidgets('a share for an account needs an email address first', (
    tester,
  ) async {
    await pumpShare(
      tester,
      token: 'token',
      initialName: 'IMG_2041.HEIC',
      initialPath: '/photos/IMG_2041.HEIC',
    );
    await tester.tap(find.text('Anyone with the link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Syncter account').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE SHARE'));
    await tester.pump();
    expect(
      find.text("Enter the other person's email address."),
      findsOneWidget,
    );
  });

  testWidgets('the first share asks for the terms, once', (tester) async {
    // The button keeps turning behind the sheet, so nothing settles.
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await pumpShare(
      tester,
      token: 'token',
      initialName: 'IMG_2041.HEIC',
      initialPath: '/photos/IMG_2041.HEIC',
    );
    await tap('CREATE SHARE');
    expect(find.text('Before you share'), findsOneWidget);
    await tap('NOT NOW');
    expect(find.textContaining('/shares/s1/'), findsNothing);

    await tap('CREATE SHARE');
    await tap('AGREE AND SHARE');
    expect(find.textContaining('/shares/s1/'), findsOneWidget);

    await tap('CREATE SHARE');
    expect(find.text('Before you share'), findsNothing);
  });
}
