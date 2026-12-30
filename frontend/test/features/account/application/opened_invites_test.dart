import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/account/application/opened_invites.dart';

void main() {
  test('a phone opens each invite link, and no other link', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = EventChannel('com.llfbandit.app_links/events');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          channel,
          MockStreamHandler.inline(
            onListen: (_, events) {
              events
                ..success('syncter://oauth/callback?code=c')
                ..success('syncter://oauth/invite/tok-2')
                ..success('https://api.syncter.com/invite/tok-1')
                ..success('https://api.syncter.com/invite/')
                ..success('https://api.syncter.com/invite/tok-1');
            },
          ),
        );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(openedInvitesProvider).take(2).toList(), [
      'tok-1',
      'tok-1',
    ]);
  });
}
