import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

class _Service implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => [
    const RepositoryConfig(id: 'r1', name: 'Backups', path: '/backups'),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'repositories load without a vault gate and carry only their id',
    () async {
      final container = ProviderContainer(
        overrides: [
          repositoryConfigServiceProvider.overrideWithValue(_Service()),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(repositoriesProvider, (_, _) {});
      addTearDown(sub.close);

      final repositories = await container.read(repositoriesProvider.future);

      expect(repositories.single.id, 'r1');
      expect(repositories.single.name, 'Backups');
    },
  );
}
