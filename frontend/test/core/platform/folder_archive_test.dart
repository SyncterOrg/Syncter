import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncter/src/core/platform/folder_archive.dart';
import 'package:syncter/src/core/platform/folder_archive_io.dart'
    show newShareFolder;

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('syncter-zip-test-'));
  tearDown(() => temp.deleteSync(recursive: true));

  test('zips an extracted folder with a root folder prefix', () async {
    final root = Directory('${temp.path}/Projects')..createSync();
    File('${root.path}/readme.txt').writeAsStringSync('hello');
    Directory('${root.path}/nested').createSync();
    File('${root.path}/nested/data.bin').writeAsBytesSync([1, 2, 3]);

    final zip = await zipExtractedFolder(root.path, archiveName: 'x.zip');
    addTearDown(() => deleteShareFolderOf(zip));
    expect(p.basename(zip), 'x.zip');
    final archive = ZipDecoder().decodeBytes(File(zip).readAsBytesSync());
    final names = archive.files.map((file) => file.name).toSet();

    expect(names, contains('Projects/readme.txt'));
    expect(names, contains('Projects/nested/data.bin'));
    expect(archive.findFile('Projects/nested/data.bin')!.content, [1, 2, 3]);
  });

  test('an empty folder gives no ZIP', () async {
    final root = Directory('${temp.path}/Empty')..createSync();
    await expectLater(
      zipExtractedFolder(root.path, archiveName: 'x.zip'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('the plain copy of a share goes, other folders stay', () async {
    final folder = await newShareFolder();
    final zip = File('${folder.path}/x.zip')..createSync();
    await deleteShareFolderOf(zip.path);
    expect(folder.existsSync(), isFalse);

    final own = File('${temp.path}/mine.txt')..createSync();
    await deleteShareFolderOf(own.path);
    expect(own.existsSync(), isTrue);
  });

  test('copies left by a closed app go after a day', () async {
    final old = await newShareFolder();
    final recent = await newShareFolder();
    addTearDown(() => recent.deleteSync(recursive: true));
    final touched = await Process.run('touch', [
      '-t',
      '202001010000',
      old.path,
    ]);
    expect(touched.exitCode, 0);

    final next = await newShareFolder();
    addTearDown(() => next.deleteSync(recursive: true));

    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
  }, skip: Platform.isWindows ? 'touch is not there on Windows' : false);
}
