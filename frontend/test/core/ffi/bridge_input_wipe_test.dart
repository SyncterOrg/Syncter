import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';

void main() {
  test('an input string is overwritten before its memory is given back', () {
    const secret = '{"password":"pässwörd"}';
    final ptr = secret.toNativeUtf8();
    final length = ptr.length;
    wipeFfiInput(ptr);
    expect(ptr.cast<Uint8>().asTypedList(length + 1), everyElement(0));
    malloc.free(ptr);
    wipeFfiInput(nullptr);
  });

  test('the bridge frees every input through the wipe', () {
    final source = File('lib/src/core/ffi/bridge.dart').readAsStringSync();
    expect('malloc.free('.allMatches(source), hasLength(1));
  });
}
