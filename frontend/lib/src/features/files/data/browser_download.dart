// Saves bytes as a file through the browser. Web builds save through a blob
// link; other platforms never reach it, since Files saves to a picked folder.
export 'browser_download_web.dart'
    if (dart.library.io) 'browser_download_io.dart';
