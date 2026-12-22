import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';

void main() {
  test(
    'a recovery with missing files is amber, a complete one is not',
    () async {
      const repository = RepositoryConfig(
        id: 'one',
        name: 'Photos',
        path: '/b',
      );
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositorySnapshotsProvider(repository)
              .overrideWith((ref) async => const []),
        ],
      );
      addTearDown(container.dispose);
      final ledger = container.read(activityLedgerServiceProvider);
      for (final (status, title) in [
        ('success', 'Recovery completed'),
        ('warning', '2 files could not be restored'),
      ]) {
        await ledger.record(
          repositoryId: 'one',
          kind: 'recovery',
          status: status,
          title: title,
          detail: '/tmp/out',
        );
      }

      final sub = container.listen(activityFeedProvider(repository), (_, _) {});
      addTearDown(sub.close);
      final feed = await container.read(
        activityFeedProvider(repository).future,
      );

      ActivityFeedItem row(String title) =>
          feed.singleWhere((item) => item.title == title);
      expect(row('2 files could not be restored').role, ToneRole.amber);
      expect(row('2 files could not be restored').icon, 'file-warning');
      expect(row('2 files could not be restored').bad, isFalse);
      expect(row('Recovery completed').role, isNull);
    },
  );
}
