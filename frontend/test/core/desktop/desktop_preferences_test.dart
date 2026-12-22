import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/desktop/desktop_preferences.dart';

void main() {
  test('defaults keep running and start at login on, notice not shown', () {
    const prefs = DesktopPreferences();

    expect(prefs.keepRunning, isTrue);
    expect(prefs.startAtLogin, isTrue);
    expect(prefs.closeNoticeShown, isFalse);
    expect(prefs.loginItemWanted, isTrue);
  });

  test('a stored value that is not a bool falls back to the default', () {
    final prefs = DesktopPreferences.fromJson({
      'keepRunning': 'no',
      'startAtLogin': false,
    });

    expect(prefs.keepRunning, isTrue);
    expect(prefs.startAtLogin, isFalse);
  });

  test('login start needs Keep running on', () {
    const prefs = DesktopPreferences(keepRunning: false);

    expect(prefs.startAtLogin, isTrue);
    expect(prefs.loginItemWanted, isFalse);
  });

  test('round trips through JSON', () {
    const prefs = DesktopPreferences(
      keepRunning: false,
      startAtLogin: false,
      closeNoticeShown: true,
      loginItemRegistered: true,
    );

    expect(DesktopPreferences.fromJson(prefs.toJson()), prefs);
  });
}
