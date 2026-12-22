import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/browser_uploads.dart';
import 'package:syncter/src/core/ffi/repository.dart';

void main() {
  test('a retry hands the chosen files over again', () async {
    final files = [
      {'name': 'a.txt', 'browserFileToken': 'token-1'},
    ];
    final staged = <Object>[];
    final released = <String>[];
    final uploads = BrowserUploads(
      stage: (files) async {
        staged.add(files);
        return {
          'success': true,
          'data': {'session_id': 'session-${staged.length + 1}'},
        };
      },
      release: released.add,
    );
    uploads.remember('session-1', files);
    const request = {
      'browser_upload_session_id': 'session-1',
      'sources': ['/upload/a.txt'],
    };

    final used = <Object?>[];
    Future<Map<String, dynamic>> run({required bool ok}) =>
        uploads.run(request, (request) async {
          used.add(request['browser_upload_session_id']);
          expect(request['sources'], ['/upload/a.txt']);
          return {'success': ok};
        });

    await run(ok: false);
    await run(ok: false);
    expect(released, isEmpty);
    await run(ok: true);

    expect(used, ['session-1', 'session-2', 'session-3']);
    expect(staged, [files, files]);
    expect(released, ['session-1']);
  });

  test('a session it does not know goes to the engine as it is', () async {
    final uploads = BrowserUploads(
      stage: (_) => fail('nothing to hand over'),
      release: (_) {},
    );
    for (var i = 0; i < 2; i++) {
      final result = await uploads.run(const {
        'browser_upload_session_id': 'old',
      }, (_) async => {'success': false, 'code': 'UPLOAD_SESSION_EXPIRED'});
      expect(result['code'], 'UPLOAD_SESSION_EXPIRED');
    }
  });

  test('a chosen file keeps the spaces of its name', () {
    final file = BrowserUploadFile(
      name: ' notes.txt ',
      relativePath: 'Docs / notes.txt ',
      browserFileToken: 'token-1',
    );
    expect(file.toMap()['name'], ' notes.txt ');
    expect(file.toMap()['relativePath'], 'Docs / notes.txt ');
  });
}
