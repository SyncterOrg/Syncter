import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/account/application/restore_approval_requests.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/data/workspace_admin_models.dart';

const _details = RestoreRequestDetails(
  backupId: 'b-1',
  backupName: 'Design 2026',
  scope: 'restore',
  paths: ['/docs/a.txt', '/docs/b.txt'],
);

void main() {
  late AppDatabase database;
  late Map<String, dynamic> Function() answer;

  setUp(() => database = AppDatabase.test(NativeDatabase.memory()));
  tearDown(() => database.close());

  /// A new object each time, as after an app restart.
  RestoreApprovalRequests requests() => RestoreApprovalRequests(
    database,
    EngineAccount(
      serverUrl: () async => 'https://server.test',
      platform: 'macos',
      call: (export, input) async => answer(),
    ),
  );

  Map<String, dynamic> request({
    String status = 'approved',
    String lifetime = 'one_use',
    bool consumed = false,
    String? expires,
  }) => {
    'success': true,
    'exit_code': 0,
    'data': {
      'request': {
        'id': 'rq-1',
        'status': status,
        'lifetime': lifetime,
        'consumed': consumed,
        if (expires != null) 'grantExpiresAt': expires,
      },
    },
  };

  test('finds a request again for the same work only', () async {
    answer = () => request();
    await requests().remember('ws-1', _details, 'rq-1');

    expect((await requests().find('ws-1', _details))?.id, 'rq-1');
    // The order of the items does not matter.
    expect(
      await requests().find(
        'ws-1',
        const RestoreRequestDetails(
          backupId: 'b-1',
          backupName: 'Renamed',
          scope: 'restore',
          paths: ['/docs/b.txt', '/docs/a.txt'],
        ),
      ),
      isNotNull,
    );
    for (final other in const [
      RestoreRequestDetails(
        backupId: 'b-1',
        backupName: 'Design 2026',
        scope: 'restore',
        paths: ['/docs/secret.txt'],
      ),
      RestoreRequestDetails(
        backupId: 'b-2',
        backupName: 'Design 2026',
        scope: 'restore',
        paths: ['/docs/a.txt', '/docs/b.txt'],
      ),
      RestoreRequestDetails(
        backupId: 'b-1',
        backupName: 'Design 2026',
        scope: 'copy_out',
        paths: ['/docs/a.txt', '/docs/b.txt'],
      ),
    ]) {
      expect(await requests().find('ws-1', other), isNull);
    }
    expect(await requests().find('ws-2', _details), isNull);
  });

  test('a used, expired or unknown request is forgotten', () async {
    final over = <Map<String, dynamic> Function()>[
      () => request(consumed: true),
      () => request(lifetime: '24h', expires: '2020-01-01T00:00:00Z'),
      () => {
        'success': false,
        'exit_code': 1,
        'error': 'not found',
        'code': 'request_not_found',
      },
    ];
    for (final state in over) {
      answer = state;
      await requests().remember('ws-1', _details, 'rq-1');
      expect(await requests().find('ws-1', _details), isNull);

      // Nothing is left to find, even if the server would answer again.
      answer = () => request();
      expect(await requests().find('ws-1', _details), isNull);
    }
  });

  test('a failed read of the server keeps the request', () async {
    await requests().remember('ws-1', _details, 'rq-1');
    answer = () => {
      'success': false,
      'exit_code': 1,
      'error': 'offline',
      'code': 'network_error',
    };
    await expectLater(requests().find('ws-1', _details), throwsA(anything));

    answer = () => request();
    expect(await requests().find('ws-1', _details), isNotNull);
  });
}
