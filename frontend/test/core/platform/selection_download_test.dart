import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncter/src/core/platform/selection_download_io.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('syncter-save-test-'));
  tearDown(() => temp.deleteSync(recursive: true));

  File write(String path, String text) => File(p.join(temp.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  List<String> names(Directory folder) =>
      folder.listSync().map((entry) => p.basename(entry.path)).toList()..sort();

  group('a folder the person picked', () {
    test(
      'gets the files when all are there, and nothing is replaced',
      () async {
        write('Taxes.pdf', 'mine');
        final folder = newDownloadFolder(temp.path);
        expect(p.dirname(folder), temp.path);
        write('$folder/Users/ada/Taxes.pdf', 'from the backup');
        write('$folder/Users/ada/2025/Taxes.pdf', 'last year');
        write('$folder/Users/ada/notes', 'notes');

        await finishDownloadFolder(folder);

        expect(names(temp), [
          'Taxes (2).pdf',
          'Taxes (3).pdf',
          'Taxes.pdf',
          'notes',
        ]);
        expect(File(p.join(temp.path, 'Taxes.pdf')).readAsStringSync(), 'mine');
        expect(
          {
            for (final n in [2, 3])
              File(p.join(temp.path, 'Taxes ($n).pdf')).readAsStringSync(),
          },
          {'from the backup', 'last year'},
        );
      },
    );

    test('loses only the part a stopped download wrote', () async {
      write('mine.txt', 'mine');
      final folder = newDownloadFolder(temp.path);
      write('$folder/part.txt', 'half');

      await discardDownloadFolder(folder);
      await discardDownloadFolder(temp.path);
      await discardDownloadFolder('');

      expect(names(temp), ['mine.txt']);
    });
  });

  group('the save dialog', () {
    late Directory engine;
    final offered = <String, Uint8List>{};
    Future<Uri?> save(String name, Uint8List bytes) async {
      offered[name] = bytes;
      return Uri.file('/picked/$name');
    }

    setUp(() {
      offered.clear();
      engine = Directory(p.join(temp.path, 'selection-1'))..createSync();
    });

    test('gets one file as it is, and the plain copy goes', () async {
      write('selection-1/Users/ada/a.txt', 'A');

      expect(await saveDownloadWithDialog(engine.path, save: save), isTrue);

      expect(offered.keys, ['a.txt']);
      expect(offered['a.txt'], 'A'.codeUnits);
      expect(engine.existsSync(), isFalse);
    });

    test('gets several files as one ZIP', () async {
      write('selection-1/Users/ada/a.txt', 'A');
      write('selection-1/Users/ada/b/a.txt', 'B');

      expect(await saveDownloadWithDialog(engine.path, save: save), isTrue);

      expect(offered.keys, ['Syncter files.zip']);
      final zip = ZipDecoder().decodeBytes(offered.values.single);
      expect(
        zip.files.where((f) => f.isFile).map((f) => p.basename(f.name)).toSet(),
        {'a.txt', 'a (2).txt'},
      );
      expect(engine.existsSync(), isFalse);
    });

    test('closed without a place saves nothing and keeps no copy', () async {
      write('selection-1/a.txt', 'A');
      expect(
        await saveDownloadWithDialog(engine.path, save: (_, _) async => null),
        isFalse,
      );
      expect(engine.existsSync(), isFalse);
    });

    test('never removes a folder the engine did not make', () async {
      write('mine/a.txt', 'A');
      final mine = Directory(p.join(temp.path, 'mine'));
      await saveDownloadWithDialog(mine.path, save: save);
      expect(File(p.join(mine.path, 'a.txt')).existsSync(), isTrue);
    });
  });
}
