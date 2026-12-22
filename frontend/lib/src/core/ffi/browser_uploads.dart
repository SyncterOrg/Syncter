/// The files chosen for browser backups, by upload session.
///
/// The engine drops a session when its backup ends, also after a failure or a
/// pause. The files are kept here until a backup of them is done, so that a
/// retry or a resume can hand them over again.
class BrowserUploads {
  BrowserUploads({required this.stage, required this.release});

  /// Hands files to the engine; the answer holds the new `session_id`.
  final Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> files)
  stage;

  /// Lets the page forget the files of a session.
  final void Function(String sessionId) release;

  final Map<String, List<Map<String, dynamic>>> _files = {};
  final Set<String> _used = {};

  void remember(String sessionId, List<Map<String, dynamic>> files) =>
      _files[sessionId] = files;

  /// Runs one backup [request] through [backup].
  Future<Map<String, dynamic>> run(
    Map<String, dynamic> request,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request) backup,
  ) async {
    const key = 'browser_upload_session_id';
    final sessionId = (request[key] as String? ?? '').trim();
    final files = _files[sessionId];
    var current = request;
    if (files != null && !_used.add(sessionId)) {
      final staged = await stage(files);
      if (staged['success'] != true) return staged;
      final data = staged['data'];
      current = {
        ...request,
        key: ((data is Map ? data : staged)['session_id'] ?? '').toString(),
      };
    }
    final result = await backup(current);
    if (result['success'] == true && sessionId.isNotEmpty) {
      _files.remove(sessionId);
      _used.remove(sessionId);
      release(sessionId);
    }
    return result;
  }
}
