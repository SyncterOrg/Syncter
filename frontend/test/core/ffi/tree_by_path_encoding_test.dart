import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';

void main() {
  test('tree_by_path is pre-encoded once per tree for storage', () {
    final entries = [
      {'name': 'a.txt', 'type': 'file', 'size': 1},
    ];
    final data = <String, dynamic>{
      'tree_by_path': {
        '/': {'tree_id': 'root', 'entries': const []},
        '/a/x': {'tree_id': 'shared', 'entries': entries},
        '/b/y/x': {'tree_id': 'shared', 'entries': entries},
        '/broken': {'tree_id': '', 'entries': const []},
      },
      'snapshot_id': 'abc',
    };

    encodeTreeByPathForStorage(data);

    expect(data.containsKey('tree_by_path'), isFalse);
    expect(data['snapshot_id'], 'abc');
    final encoded = data['tree_by_path_json'] as Map<String, List<String>>;
    expect(encoded.keys, unorderedEquals(['/', '/a/x', '/b/y/x']));
    expect(encoded['/a/x']![0], 'shared');
    expect(jsonDecode(encoded['/a/x']![1]), entries);
    // Identical trees share one encoded string instance.
    expect(identical(encoded['/a/x']![1], encoded['/b/y/x']![1]), isTrue);
  });
}
