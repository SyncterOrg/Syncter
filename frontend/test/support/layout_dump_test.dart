import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'layout_dump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dumpLayout writes text and decoration layout as JSON', (
    tester,
  ) async {
    setLayoutSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          backgroundColor: Color(0xFF000000),
          body: Padding(
            padding: EdgeInsets.only(left: 24, top: 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Title',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF5F5F5),
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'Body',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFF939393),
                  ),
                ),
                SizedBox(height: 8),
                SizedBox(
                  width: 100,
                  height: 40,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFF0A0A0A),
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final dir = Directory.systemTemp.createTempSync('viscmp-dump');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/layout.json';
    await dumpLayout(tester, path);

    final doc =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final texts = (doc['texts'] as List).cast<Map<String, dynamic>>();
    final shapes = (doc['shapes'] as List).cast<Map<String, dynamic>>();

    expect(doc['background'], '#000000FF');
    expect((doc['surface'] as Map)['topPadding'], kBoardStatusBarHeight);

    final title = texts.singleWhere((t) => t['text'] == 'Title');
    final titleRect = tester.getRect(find.text('Title'));
    expect(title['x'], titleRect.left);
    expect(title['y'], titleRect.top);
    expect(title['w'], titleRect.width);
    expect(title['fontSize'], 28.0);
    expect(title['fontWeight'], 700);
    expect(title['color'], '#F5F5F5FF');

    final body = texts.singleWhere((t) => t['text'] == 'Body');
    expect(body['fontSize'], 13.5);
    expect(body['fontWeight'], 400);
    expect(body['color'], '#939393FF');

    final boxFinder = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == const Color(0xFF0A0A0A),
    );
    final box = tester.getRect(boxFinder);
    final shape = shapes.singleWhere(
      (s) => s['type'] == 'DecoratedBox' && s['color'] == '#0A0A0AFF',
    );
    expect(shape['radius'], 16.0);
    expect(shape['x'], box.left);
    expect(shape['y'], box.top);
    expect(shape['w'], box.width);
    expect(shape['h'], box.height);
  });
}
