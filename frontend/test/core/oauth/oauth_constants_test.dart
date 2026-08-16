import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/oauth/oauth_constants.dart';

void main() {
  test('native callback matcher agrees with the registered app link', () {
    expect(
      OAuthConstants.isNativeCallback(
        Uri.parse('syncter://oauth/callback?code=code&state=state'),
      ),
      isTrue,
    );
    expect(
      OAuthConstants.isNativeCallback(
        Uri.parse('restic://oauth/callback?code=code&state=state'),
      ),
      isFalse,
    );
    expect(
      OAuthConstants.isNativeCallback(Uri.parse('syncter://oauth/other')),
      isFalse,
    );
  });
}
