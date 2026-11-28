import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_providers.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

class _Gate extends VaultGateController {
  @override
  VaultGateState build() => VaultGateState.locked;

  void open() => state = VaultGateState.unlocked;
}

class _Service implements RepositoryConfigService {
  bool unlocked = false;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => [
    RepositoryConfig(
      id: 'r1',
      name: 'Backups',
      path: '/backups',
      password: unlocked ? 'secret' : '',
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('unlocking the vault reloads backup passwords', () async {
    final service = _Service();
    final container = ProviderContainer(
      overrides: [
        vaultGateControllerProvider.overrideWith(_Gate.new),
        repositoryConfigServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(repositoriesProvider, (_, _) {});
    addTearDown(sub.close);

    expect(
      (await container.read(repositoriesProvider.future)).single.password,
      '',
    );

    service.unlocked = true;
    (container.read(vaultGateControllerProvider.notifier) as _Gate).open();

    expect(
      (await container.read(repositoriesProvider.future)).single.password,
      'secret',
    );
  });
}
