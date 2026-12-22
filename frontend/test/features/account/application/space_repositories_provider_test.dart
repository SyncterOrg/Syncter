import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/account/application/space_repositories_provider.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

class _FakeFfi implements FFIRepository {
  _FakeFfi(this.rows);

  final List<Map<String, dynamic>>? rows;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async {
    final rows = this.rows;
    if (rows == null) throw StateError('key store closed');
    return rows;
  }
}

class _Space extends ActiveSpace {
  _Space(this.id);

  final String id;

  @override
  String build() => id;
}

const _workspace = AccountWorkspace(
  id: 'w1',
  name: 'Team',
  role: 'member',
  roleName: 'Member',
  status: 'active',
  keyGeneration: 1,
  keyChangeNeeded: false,
  waitingForTeam: false,
);

const _personal = RepositoryConfig(id: 'p1', name: 'Mine', path: '/p');
const _team = RepositoryConfig(id: 't1', name: 'Shared', path: '/t');

Future<List<RepositoryConfig>> _shown(
  String space, {
  List<Map<String, dynamic>>? rows = const [
    {'id': 'p1', 'workspaceId': ''},
    {'id': 't1', 'workspaceId': 'w1'},
  ],
  List<AccountWorkspace> workspaces = const [_workspace],
}) {
  final container = ProviderContainer(
    overrides: [
      repositoriesProvider.overrideWith((ref) async => [_personal, _team]),
      accountWorkspacesProvider.overrideWith((ref) async => workspaces),
      activeSpaceProvider.overrideWith(() => _Space(space)),
      ffiRepositoryProvider.overrideWithValue(_FakeFfi(rows)),
    ],
  );
  addTearDown(container.dispose);
  return container
      .read(accountWorkspacesProvider.future)
      .then((_) => container.read(spaceRepositoriesProvider.future));
}

List<String> _ids(List<RepositoryConfig> list) => [for (final r in list) r.id];

void main() {
  test('Personal shows only backups outside any workspace', () async {
    expect(_ids(await _shown('')), ['p1']);
  });

  test('a workspace space shows only that workspace\'s backups', () async {
    expect(_ids(await _shown('w1')), ['t1']);
  });

  test('without workspaces every backup is Personal', () async {
    expect(_ids(await _shown('', rows: null, workspaces: const [])), [
      'p1',
      't1',
    ]);
  });

  test('an unreadable key store shows Personal only', () async {
    expect(_ids(await _shown('', rows: null)), ['p1', 't1']);
    expect(_ids(await _shown('w1', rows: null)), isEmpty);
  });
}
