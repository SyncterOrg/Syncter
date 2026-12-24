import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/platform/secret_clipboard.dart';

void main() {
  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// A clipboard like the one of the system.
  String? board;
  void useClipboard() {
    board = null;
    messenger().setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        board = (call.arguments as Map)['text'] as String;
      } else if (call.method == 'Clipboard.getData') {
        return {'text': board};
      }
      return null;
    });
    addTearDown(
      () => messenger().setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  testWidgets('Linux empties the clipboard after a minute', (tester) async {
    useClipboard();
    expect(await copySecret('KEY'), isTrue);
    await tester.pump(secretClipboardTime - const Duration(seconds: 1));
    expect(board, 'KEY');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(board, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('what was copied after the key stays', (tester) async {
    useClipboard();
    await copySecret('KEY');
    await Clipboard.setData(const ClipboardData(text: 'mine'));
    await tester.pump(secretClipboardTime);
    await tester.pump();
    expect(board, 'mine');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'the Mac and phones copy it themselves, marked as a secret',
    (tester) async {
      const channel = MethodChannel('org.syncter/clipboard');
      useClipboard();
      final calls = <MethodCall>[];
      messenger().setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger().setMockMethodCallHandler(channel, null));

      expect(await copySecret('KEY'), isTrue);
      expect(calls.single.method, 'copySecret');
      expect(calls.single.arguments, {'text': 'KEY', 'milliseconds': 60000});
      expect(board, isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
