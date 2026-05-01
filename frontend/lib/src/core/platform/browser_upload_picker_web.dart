// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../ffi/repository.dart';
import 'browser_upload_registry.dart';

Future<List<BrowserUploadFile>> pickBrowserUploadFiles() {
  return _pickBrowserUploadEntries(directory: false);
}

Future<List<BrowserUploadFile>> pickBrowserUploadDirectory() {
  return _pickBrowserUploadEntries(directory: true);
}

Future<List<BrowserUploadFile>> _pickBrowserUploadEntries({
  required bool directory,
}) async {
  final input = html.FileUploadInputElement()..multiple = true;
  if (directory) {
    input.setAttribute('webkitdirectory', '');
    input.setAttribute('directory', '');
  }

  input.style.display = 'none';
  html.document.body?.append(input);

  final finished = Completer<void>();
  late final StreamSubscription<html.Event> changeSubscription;
  late final StreamSubscription<html.Event> focusSubscription;

  changeSubscription = input.onChange.listen((_) {
    if (!finished.isCompleted) {
      finished.complete();
    }
  });
  focusSubscription = html.window.onFocus.listen((_) {
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (!finished.isCompleted) {
        finished.complete();
      }
    });
  });

  input.click();
  await finished.future;

  await changeSubscription.cancel();
  await focusSubscription.cancel();

  final files = input.files?.toList(growable: false) ?? const <html.File>[];
  input.remove();
  if (files.isEmpty) {
    return const [];
  }

  final selections = <BrowserUploadFile>[];
  for (final file in files) {
    final token = registerBrowserUploadFile(file);
    final relativePath = directory
        ? _stringProperty(file, 'webkitRelativePath')
        : null;
    selections.add(
      BrowserUploadFile(
        name: file.name,
        relativePath: (relativePath == null || relativePath.trim().isEmpty)
            ? file.name
            : relativePath.trim(),
        size: file.size,
        modifiedAtMillis: file.lastModified,
        browserFileToken: token,
      ),
    );
  }

  return selections;
}

String? _stringProperty(Object object, String property) {
  final value = (object as JSObject)[property];
  if (value == null) {
    return null;
  }
  return (value as JSString).toDart;
}
