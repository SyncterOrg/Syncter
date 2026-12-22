import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:syncter/src/core/platform/folder_archive.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';

/// Device-level E2E for the folder-share path.
///
/// It intentionally exercises the real archive encoder on the device and opens
/// the real ShareFileScreen with the resulting ZIP. The FFI extraction
/// step still needs a real repository fixture; when one is available, the same
/// flow can be used after `extractFileWithProgress`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('folder archive is created off the UI isolate and shared', (
    tester,
  ) async {
    final temp = await Directory.systemTemp.createTemp('syncter-folder-e2e-');
    addTearDown(() => temp.delete(recursive: true));
    final folder = Directory('${temp.path}/Projects')..createSync();
    File('${folder.path}/notes.txt').writeAsStringSync('E2E');
    Directory('${folder.path}/nested').createSync();
    File('${folder.path}/nested/data.bin').writeAsBytesSync([7, 8, 9]);

    final zip = await zipExtractedFolder(
      folder.path,
      archiveName: 'Projects.zip',
    );
    addTearDown(() => deleteShareFolderOf(zip));
    final archive = ZipDecoder().decodeBytes(File(zip).readAsBytesSync());
    expect(
      archive.files.map((file) => file.name),
      containsAll(['Projects/notes.txt', 'Projects/nested/data.bin']),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ShareFileScreen(initialName: 'Projects.zip', initialPath: zip),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Projects.zip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
