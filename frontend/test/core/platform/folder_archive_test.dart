import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/platform/folder_archive.dart';

void main() {
  test('zips an extracted folder with a root folder prefix', () async {
    final temp = await Directory.systemTemp.createTemp('syncter-zip-test-');
    addTearDown(() => temp.delete(recursive: true));
    final root = Directory('${temp.path}/Projects')..createSync();
    File('${root.path}/readme.txt').writeAsStringSync('hello');
    Directory('${root.path}/nested').createSync();
    File('${root.path}/nested/data.bin').writeAsBytesSync([1, 2, 3]);

    final bytes = await zipExtractedFolder(root.path, archiveName: 'x.zip');
    final archive = ZipDecoder().decodeBytes(bytes);
    final names = archive.files.map((file) => file.name).toSet();

    expect(names, contains('Projects/readme.txt'));
    expect(names, contains('Projects/nested/data.bin'));
  });
}
