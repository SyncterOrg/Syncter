import 'dart:convert' show utf8;
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/scheduler_native.dart';

void main() {
  test('invoke releases response exactly once and frees input', () {
    var releases = 0;
    String? seenInput;
    final result = invokeSchedulerExport(
      export: 'SyncterTest',
      inputJson: '{"a":1}',
      call: (input) {
        seenInput = input == nullptr ? null : input.toDartString();
        return '{"success":true,"data":{"ok":true}}'.toNativeUtf8();
      },
      releaseString: (pointer) {
        releases++;
        malloc.free(pointer);
      },
    );
    expect(result, '{"success":true,"data":{"ok":true}}');
    expect(seenInput, '{"a":1}');
    expect(releases, 1);
  });

  test('invoke passes null pointer for exports with no input', () {
    Pointer<Utf8>? seen;
    final result = invokeSchedulerExport(
      export: 'SyncterSchedulerState',
      inputJson: null,
      call: (input) {
        seen = input;
        return '{"success":true,"data":{}}'.toNativeUtf8();
      },
      releaseString: (pointer) => malloc.free(pointer),
    );
    expect(result, '{"success":true,"data":{}}');
    expect(seen, nullptr);
  });

  test('a null response is rejected without releasing null', () {
    var releases = 0;
    expect(
      () => invokeSchedulerExport(
        export: 'SyncterTest',
        inputJson: '{}',
        call: (_) => nullptr,
        releaseString: (_) => releases++,
      ),
      throwsStateError,
    );
    expect(releases, 0);
  });

  test('a throwing call still frees input and does not release a response', () {
    var releases = 0;
    String? seenInput;
    expect(
      () => invokeSchedulerExport(
        export: 'SyncterTest',
        inputJson: '{"x":"y"}',
        call: (input) {
          seenInput = input.toDartString();
          throw StateError('boom');
        },
        releaseString: (_) => releases++,
      ),
      throwsStateError,
    );
    expect(seenInput, '{"x":"y"}');
    expect(releases, 0);
  });

  test('the input buffer is wiped before the response is released', () {
    const input = '{"vault_key_b64":"c2VjcmV0"}';
    final length = utf8.encode(input).length + 1;
    Pointer<Utf8>? inputPtr;
    var inputBytes = <int>[];
    var releaseSawWiped = false;
    final result = invokeSchedulerExport(
      export: 'SyncterSchedulerSetVault',
      inputJson: input,
      call: (pointer) {
        inputPtr = pointer;
        inputBytes = pointer.cast<Uint8>().asTypedList(length).toList();
        return '{"success":true,"data":{}}'.toNativeUtf8();
      },
      releaseString: (pointer) {
        final bytes = inputPtr!.cast<Uint8>().asTypedList(length);
        releaseSawWiped = bytes.every((byte) => byte == 0);
        malloc.free(pointer);
      },
    );
    expect(result, '{"success":true,"data":{}}');
    expect(inputBytes.any((byte) => byte != 0), isTrue);
    expect(releaseSawWiped, isTrue);
  });
}
