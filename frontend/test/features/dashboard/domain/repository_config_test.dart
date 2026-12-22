import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

void main() {
  test('serializing a repository never includes its restic key', () {
    const repository = RepositoryConfig(
      id: 'repo-1',
      name: 'Personal archive',
      path: '/tmp/personal',
    );

    final json = repository.toJson();

    expect(json.containsKey('password'), isFalse);
    expect(jsonEncode(json), isNot(contains('super-secret-backup-key')));
    expect(json['id'], 'repo-1');
    expect(json['name'], 'Personal archive');
  });

  test('legacy JSON with a password parses and the password is dropped', () {
    final withPassword = RepositoryConfig.fromJson({
      'id': 'repo-1',
      'name': 'Old archive',
      'path': '/tmp/old',
      'password': 'legacy-key',
    });
    expect(withPassword.id, 'repo-1');
    expect(jsonEncode(withPassword.toJson()), isNot(contains('legacy-key')));

    final withoutPassword = RepositoryConfig.fromJson({
      'id': 'repo-2',
      'name': 'Newer archive',
      'path': '/tmp/new',
    });
    expect(withoutPassword.id, 'repo-2');
  });
}
