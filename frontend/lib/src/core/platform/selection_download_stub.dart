/// A browser saves a download itself, so none of this is reached on the web.
String newDownloadFolder(String pickedFolder) =>
    throw UnsupportedError('Downloads into a folder need a native build.');

bool isDownloadFolder(String path) => false;

Future<void> finishDownloadFolder(String folder) =>
    throw UnsupportedError('Downloads into a folder need a native build.');

Future<void> discardDownloadFolder(String folder) async {}

Future<void> discardExtractedFolder(String folder) async {}

Future<bool> saveDownloadWithDialog(String folder) =>
    throw UnsupportedError('The save dialog needs a native build.');
