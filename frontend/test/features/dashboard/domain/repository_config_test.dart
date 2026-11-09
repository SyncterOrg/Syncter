import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

void main() {
  test('serializing a repository never includes its restic key', () {
    const repository = RepositoryConfig(
      id: 'repo-1',
      name: 'Personal archive',
      path: '/tmp/personal',
      password: 'super-secret-backup-key',
    );

    final json = repository.toJson();

    expect(json.containsKey('password'), isFalse);
    expect(jsonEncode(json), isNot(contains('super-secret-backup-key')));
    expect(json['id'], 'repo-1');
    expect(json['name'], 'Personal archive');
  });

  test('legacy JSON without or with a password still parses', () {
    final withPassword = RepositoryConfig.fromJson({
      'id': 'repo-1',
      'name': 'Old archive',
      'path': '/tmp/old',
      'password': 'legacy-key',
    });
    expect(withPassword.password, 'legacy-key');

    final withoutPassword = RepositoryConfig.fromJson({
      'id': 'repo-2',
      'name': 'Newer archive',
      'path': '/tmp/new',
    });
    expect(withoutPassword.password, isEmpty);
  });
}
