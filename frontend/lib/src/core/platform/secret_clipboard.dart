import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../ffi/locations_bridge.dart';

/// How long a copied secret stays on the clipboard. The engine has the same
/// time for Windows.
const secretClipboardTime = Duration(minutes: 1);

const _channel = MethodChannel('org.syncter/clipboard');

Timer? _clear;

/// Copies a recovery key or code. The system is asked to keep it on this
/// device and out of its clipboard history, and the clipboard is emptied after
/// [secretClipboardTime] unless something else was copied since.
///
/// False means that the text stays: a browser lets no page look at the
/// clipboard later.
Future<bool> copySecret(String text) async {
  if (kIsWeb) {
    await Clipboard.setData(ClipboardData(text: text));
    return false;
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
      final answer = await invokeLocations('copySecret', text);
      if (answer['success'] != true) throw StateError('${answer['code']}');
    case TargetPlatform.linux || TargetPlatform.fuchsia:
      _clear?.cancel();
      await Clipboard.setData(ClipboardData(text: text));
      _clear = Timer(secretClipboardTime, () => unawaited(_clearIf(text)));
    case TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.macOS:
      await _channel.invokeMethod<void>('copySecret', {
        'text': text,
        'milliseconds': secretClipboardTime.inMilliseconds,
      });
  }
  return true;
}

Future<void> _clearIf(String text) async {
  try {
    final now = await Clipboard.getData(Clipboard.kTextPlain);
    if (now?.text == text) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  } on Object catch (error) {
    debugPrint('[copySecret] not cleared: ${error.runtimeType}');
  }
}
