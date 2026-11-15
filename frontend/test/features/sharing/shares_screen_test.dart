import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/shares_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase();

  Future<void> pumpShares(
    WidgetTester tester, {
    required List<Map<String, dynamic>> rows,
    Object? error,
  }) async {
    // The fake only exercises the list state; it never opens the database,
    // so the test does not need the auth database fixture.
    final service = _FakeSharingService(database, rows: rows, error: error);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharingServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(home: SharesScreen()),
      ),
    );
    // The fake list future resolves in a microtask; fixed pumps avoid
    // waiting on the database's long-lived timers in pumpAndSettle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('shows a designed empty state instead of a blank list', (
    tester,
  ) async {
    await pumpShares(tester, rows: const []);
    expect(find.text('No shares yet'), findsOneWidget);
    expect(
      find.text(
        'Files you share, or that others share with you, will appear here.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('shows a named load failure and a retry action', (tester) async {
    await pumpShares(
      tester,
      rows: const [],
      error: const SharingException('Sign in before sharing.'),
    );
    expect(find.text('Could not load shares'), findsOneWidget);
    expect(find.text('Sign in before sharing.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('asks before revoking an owner share', (tester) async {
    await pumpShares(
      tester,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
        },
      ],
    );
    await tester.tap(find.text('Revoke'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Revoke this share?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Revoke this share?'), findsNothing);
  });
}

class _FakeSharingService extends SharingService {
  _FakeSharingService(AppDatabase database, {required this.rows, this.error})
    : super(SyncClientService(database: database));

  final List<Map<String, dynamic>> rows;
  final Object? error;

  @override
  Future<List<Map<String, dynamic>>> listShares() async {
    if (error != null) throw error!;
    return rows;
  }
}
