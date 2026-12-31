import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/shares_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase();

  Future<_FakeSharingService> pumpShares(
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
    return service;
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
    expect(find.text('TRY AGAIN'), findsOneWidget);
  });

  testWidgets('an empty share link shows the inline field error', (
    tester,
  ) async {
    await pumpShares(tester, rows: const []);
    await tester.tap(find.text('OPEN LINK'));
    await tester.pump();
    expect(find.text('Enter a share link.'), findsOneWidget);
  });

  testWidgets('a share that is over offers nothing to do', (tester) async {
    final past = DateTime.now().subtract(const Duration(days: 1));
    await pumpShares(
      tester,
      rows: [
        {
          'id': 'a',
          'kind': 'account',
          'owner': false,
          'ready': true,
          'owner_email': 'sam@example.com',
        },
        {
          'id': 'd',
          'kind': 'account',
          'owner': true,
          'ready': true,
          'recipient_email': 'lee@example.com',
          'revoked_at': past.toUtc().toIso8601String(),
        },
        {'id': 'b', 'kind': 'public', 'owner': true, 'ready': false},
        {
          'id': 'c',
          'kind': 'account',
          'owner': false,
          'ready': true,
          'owner_email': 'sam@example.com',
          'expires_at': past.toUtc().toIso8601String(),
        },
      ],
    );
    expect(find.text('From sam@example.com'), findsOneWidget);
    expect(find.text('Anyone with the link · not uploaded'), findsOneWidget);
    expect(find.text('From sam@example.com · expired'), findsOneWidget);
    expect(find.text('To lee@example.com · revoked'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Revoke'), findsOneWidget);
  });

  const received = {
    'id': 'r1',
    'kind': 'account',
    'owner': false,
    'ready': true,
    'file_path': 'prize.zip',
    'owner_email': 'sam@example.com',
  };

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
  }

  /// Without waiting for the toast that follows to end.
  Future<void> closeSheet(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a report names a reason and can block the sender too', (
    tester,
  ) async {
    final service = await pumpShares(tester, rows: const [received]);
    await openMenu(tester);
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('SEND REPORT'));
    await tester.pumpAndSettle();
    expect(service.calls, isEmpty, reason: 'no reason was chosen');

    await tester.tap(find.text('A virus or a scam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SEND REPORT'));
    await closeSheet(tester);
    expect(service.calls, ['report r1 malware', 'block r1']);
    expect(find.text('Report sent. Blocked sam@example.com.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a block can be undone, and ended from Blocked people', (
    tester,
  ) async {
    final service = await pumpShares(tester, rows: const [received]);
    expect(find.text('Blocked people'), findsNothing);
    await openMenu(tester);
    await tester.tap(find.text('Block sam@example.com'));
    await closeSheet(tester);
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(service.calls, ['block r1', 'unblock sam']);

    await openMenu(tester);
    await tester.tap(find.text('Block sam@example.com'));
    await closeSheet(tester);
    await tester.tap(find.text('Blocked people'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(service.calls.last, 'unblock sam');
    expect(find.text('Blocked people'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('an Undo that fails after leaving the screen says so', (
    tester,
  ) async {
    final service = _FakeSharingService(database, rows: const [received]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharingServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          home: Scaffold(key: rootToastAnchorKey, body: const Text('home')),
        ),
      ),
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator
        .push<void>(MaterialPageRoute(builder: (_) => const SharesScreen()))
        .ignore();
    await tester.pumpAndSettle();
    await openMenu(tester);
    await tester.tap(find.text('Block sam@example.com'));
    await closeSheet(tester);
    navigator.pop();
    await closeSheet(tester);
    expect(find.byType(SharesScreen), findsNothing);
    service.unblockError = const SharingException('offline');
    await tester.tap(find.text('UNDO'));
    await closeSheet(tester);
    expect(find.text('Could not unblock sam@example.com'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a pasted link can be reported', (tester) async {
    final service = await pumpShares(tester, rows: const []);
    expect(find.text('Report this link'), findsNothing);
    Future<void> report(String link) async {
      await tester.enterText(find.byType(EditableText), link);
      await tester.pump();
      await tester.tap(find.text('Report this link'));
      await tester.pumpAndSettle();
    }

    await report('https://share.example/api/v1/shares/p1/download#key=abc');
    // A link does not say who made it, so nobody can be blocked.
    expect(find.textContaining('Block '), findsNothing);
    await tester.tap(find.text('Spam or unwanted'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SEND REPORT'));
    await tester.pumpAndSettle();
    expect(service.calls, ['report p1 spam']);

    await report('https://elsewhere.example/api/v1/shares/p2/download#key=abc');
    await tester.tap(find.text('Spam or unwanted'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SEND REPORT'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This link is on another server.'), findsOne);

    service.account = false;
    await report('https://share.example/api/v1/shares/p1/download#key=abc');
    expect(find.textContaining('Sign in to report a link'), findsOne);
    expect(service.calls, ['report p1 spam']);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('opening Shares lets others share with this device', (
    tester,
  ) async {
    final service = await pumpShares(tester, rows: const []);
    expect(service.published, 1);
  });

  testWidgets('revoking a share removes it at once and offers Undo', (
    tester,
  ) async {
    final service = await pumpShares(
      tester,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    );

    await tester.tap(find.text('Revoke'));
    await tester.pump();

    // The UI acts at once: no confirm dialog, the row is gone and the
    // irreversible call has not run yet.
    expect(find.text('Revoke this share?'), findsNothing);
    expect(find.text('Q3-report.pdf'), findsNothing);
    expect(find.text('Share revoked.'), findsOneWidget);
    expect(service.revokedIds, isEmpty);

    // The toast slides in over 240 ms; tap Undo once it has landed.
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(find.text('Q3-report.pdf'), findsOneWidget);
    expect(service.revokedIds, isEmpty);

    // Undo cancelled the commit for good, not just until the window ends.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.revokedIds, isEmpty);
  });

  testWidgets('the revoke commits when the Undo toast expires', (tester) async {
    final service = await pumpShares(
      tester,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    );

    await tester.tap(find.text('Revoke'));
    await tester.pump();
    expect(service.revokedIds, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(service.revokedIds, ['share-1']);
    expect(find.text('Q3-report.pdf'), findsNothing);
    // The toast fades out over 160 ms after it expires.
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Share revoked.'), findsNothing);
  });

  testWidgets('leaving the screen before the window still commits once', (
    tester,
  ) async {
    final service = _FakeSharingService(
      database,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharingServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SharesScreen(),
                    ),
                  ),
                  child: const Text('Open shares'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open shares'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Revoke'));
    await tester.pump();
    expect(service.revokedIds, isEmpty);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    // Finish the pop transition only: pumpAndSettle would run the toast
    // animation to its 5 s expiry and commit before we can observe it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(find.text('Shares'), findsNothing);
    expect(service.revokedIds, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.revokedIds, ['share-1']);

    // No second commit when the already-dismissed screen stays gone.
    await tester.pump(const Duration(seconds: 2));
    expect(service.revokedIds, ['share-1']);
  });

  testWidgets('a revoke that fails after leaving the screen says so', (
    tester,
  ) async {
    final service = _FakeSharingService(
      database,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    )..revokeError = const SharingException('offline');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharingServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          home: Scaffold(key: rootToastAnchorKey, body: const Text('home')),
        ),
      ),
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator
        .push<void>(MaterialPageRoute(builder: (_) => const SharesScreen()))
        .ignore();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revoke'));
    await tester.pump();
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(SharesScreen), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Could not revoke the share'), findsOneWidget);
    expect(find.text('It still works. Try again.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a second revoke in the window commits once per share', (
    tester,
  ) async {
    final service = await pumpShares(
      tester,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
        {
          'id': 'share-2',
          'file_path': 'Taxes 2025.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    );

    await tester.tap(find.text('Revoke').first);
    await tester.pump();
    expect(find.text('Q3-report.pdf'), findsNothing);
    await tester.tap(find.text('Revoke').first);
    await tester.pump();
    expect(find.text('Taxes 2025.pdf'), findsNothing);
    // The second Revoke toast replaces the first and commits its pending
    // revoke at once.
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.revokedIds, ['share-1']);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.revokedIds, hasLength(2));
    expect(service.revokedIds.toSet(), {'share-1', 'share-2'});
  });

  testWidgets('a pending revoke is not revived by another revoke reloading', (
    tester,
  ) async {
    final service = await pumpShares(
      tester,
      rows: const [
        {
          'id': 'share-1',
          'file_path': 'Q3-report.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
        {
          'id': 'share-2',
          'file_path': 'Taxes 2025.pdf',
          'kind': 'public',
          'revoked_at': null,
          'owner': true,
          'ready': true,
        },
      ],
    );

    await tester.tap(find.text('Revoke').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Revoke').first);
    await tester.pump();

    // The first revoke commits and reloads the list; the reload still
    // contains share-2 on the server, but its Undo window is open, so it
    // must stay hidden.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.revokedIds, ['share-1']);
    expect(find.text('Taxes 2025.pdf'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.revokedIds, hasLength(2));
    expect(service.revokedIds.toSet(), {'share-1', 'share-2'});
    expect(find.text('Taxes 2025.pdf'), findsNothing);
  });
}

class _Sync extends SyncClientService {
  _Sync(AppDatabase database) : super(database: database);

  @override
  String get serverUrl => 'https://share.example';
}

class _FakeSharingService extends SharingService {
  _FakeSharingService(
    AppDatabase database, {
    required List<Map<String, dynamic>> rows,
    this.error,
  }) : _rows = [...rows],
       super(_Sync(database));

  List<Map<String, dynamic>> _rows;
  final List<String> calls = [];
  List<BlockedPerson> blocked = const [];
  bool account = true;
  Object? unblockError;

  @override
  Future<bool> signedIn() async => account;

  @override
  Future<void> reportShare(String id, ShareReportReason reason) async =>
      calls.add('report $id ${reason.name}');

  @override
  Future<String> blockSender(String shareId) async {
    calls.add('block $shareId');
    blocked = const [(id: 'sam', email: 'sam@example.com')];
    return 'sam';
  }

  @override
  Future<void> unblock(String personId) async {
    if (unblockError != null) throw unblockError!;
    calls.add('unblock $personId');
    blocked = const [];
  }

  @override
  Future<List<BlockedPerson>> blockedPeople() async => blocked;

  final Object? error;
  final List<String> revokedIds = [];
  int published = 0;
  Object? revokeError;

  @override
  Future<void> publishIdentity() async => published++;

  @override
  Future<List<Map<String, dynamic>>> listShares() async {
    if (error != null) throw error!;
    return _rows;
  }

  @override
  Future<void> revokeShare(String id) async {
    if (revokeError != null) throw revokeError!;
    revokedIds.add(id);
    _rows = _rows.where((row) => row['id'] != id).toList();
  }
}
