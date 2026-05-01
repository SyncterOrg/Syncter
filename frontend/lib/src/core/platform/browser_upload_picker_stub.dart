import '../ffi/repository.dart';

Future<List<BrowserUploadFile>> pickBrowserUploadFiles() async {
  throw UnsupportedError(
    'Browser upload picking is only available in the web build.',
  );
}

Future<List<BrowserUploadFile>> pickBrowserUploadDirectory() async {
  throw UnsupportedError(
    'Browser directory upload is only available in the web build.',
  );
}
