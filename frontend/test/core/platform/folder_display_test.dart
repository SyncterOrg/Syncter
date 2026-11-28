import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/platform/folder_display.dart';

void main() {
  const ios =
      '/var/mobile/Containers/Shared/AppGroup/29C81458-CF80-4E0A-B3D9-'
      '12FE326EA81B/File Provider Storage';

  test('iOS On My iPhone', () {
    expect(friendlyFolderPath(ios, home: '/x'), 'On My iPhone');
    expect(
      friendlyFolderPath('$ios/Photos', home: '/x'),
      'On My iPhone/Photos',
    );
    expect(friendlyFolderName('$ios/Photos', home: '/x'), 'Photos');
    expect(friendlyFolderName(ios, home: '/x'), 'On My iPhone');
  });

  test('iCloud Drive and Android storage', () {
    expect(
      friendlyFolderPath(
        '/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Docs',
        home: '/x',
      ),
      'iCloud Drive/Docs',
    );
    expect(
      friendlyFolderPath('/storage/emulated/0/DCIM', home: '/x'),
      'Internal storage/DCIM',
    );
  });

  test('app Documents container', () {
    expect(
      friendlyFolderPath(
        '/var/mobile/Containers/Data/Application/'
        '0F3B7E1A-1111-2222-3333-444455556666/Documents/Backups',
        home: '/x',
      ),
      'Syncter/Backups',
    );
  });

  test('desktop home becomes ~', () {
    expect(
      friendlyFolderPath('/Users/ana/Documents', home: '/Users/ana'),
      '~/Documents',
    );
    expect(friendlyFolderName('/Users/ana', home: '/Users/ana'), '~');
    expect(friendlyFolderPath('/srv/data', home: '/Users/ana'), '/srv/data');
    expect(friendlyFolderName('/srv/data', home: '/Users/ana'), 'data');
  });
}
