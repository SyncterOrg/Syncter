import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';

void main() {
  test('stores and filters activity events by repository', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final service = ActivityLedgerService(database);

    await service.record(
      repositoryId: 'one',
      kind: 'recovery',
      status: 'success',
      title: 'Recovery completed',
      detail: '/tmp/out',
    );
    await service.record(
      repositoryId: 'two',
      kind: 'recovery',
      status: 'error',
      title: 'Recovery failed',
      detail: '/tmp/out',
    );

    final one = await service.recent('one');
    expect(one, hasLength(1));
    expect(one.single.title, 'Recovery completed');
    final two = await service.recent('two');
    expect(two.single.status, 'error');
  });
}
