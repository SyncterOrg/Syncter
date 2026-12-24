import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/data/backup_versions_service.dart';

void main() {
  test('the backups are found with no screen watching them', () async {
    const backup = RepositoryConfig(
      id: 'b1',
      name: 'Photos',
      path: '/b1',
      type: 'local',
    );
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        repositoriesProvider.overrideWith((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return const [backup];
        }),
        backupVersionsServiceProvider.overrideWithValue(
          BackupVersionsService(
            (method, payload) async => {
              'success': true,
              'data': {'token': 't1'},
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final byToken = await container.read(backupsByTokenProvider.future);

    expect(byToken, {'t1': backup});
  });
}
