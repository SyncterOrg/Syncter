import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/settings/presentation/command_line_row.dart';

void main() {
  Future<String> copied(WidgetTester tester, String tool) async {
    String? text;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.3,
          maxScaleFactor: 1.3,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: CommandLineRow(tool: tool, minHeight: 64),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Copy'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining(text!), findsOneWidget);
    return text!;
  }

  testWidgets('shows the one command that puts syncter on the PATH', (
    tester,
  ) async {
    expect(
      await copied(
        tester,
        '/Applications/Syncter.app/Contents/Helpers/syncter',
      ),
      '/Applications/Syncter.app/Contents/Helpers/syncter install',
    );
    expect(
      await copied(tester, "/Users/a/Bob's apps/syncter"),
      r"""'/Users/a/Bob'\''s apps/syncter' install""",
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('on Windows it names the folder to add to Path', (tester) async {
    expect(
      await copied(tester, r'C:\Program Files\Syncter\bin\syncter.exe'),
      r'C:\Program Files\Syncter\bin',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
