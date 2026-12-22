import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/application/device_name_provider.dart';

void main() {
  group('deviceNameProvider', () {
    final cases =
        <String, ({Future<String?> Function() lookup, String expected})>{
          'macOS': (
            lookup: () async => "Alex's MacBook Pro",
            expected: "Alex's MacBook Pro",
          ),
          'Linux': (
            lookup: () async => "Alex's ThinkPad",
            expected: "Alex's ThinkPad",
          ),
          'Windows': (
            lookup: () async => 'DESKTOP-AB12CD',
            expected: 'DESKTOP-AB12CD',
          ),
          'Android': (
            lookup: () async => 'Pixel 9',
            expected: 'Pixel 9',
          ),
          'iOS': (
            lookup: () async => "Alex's iPhone",
            expected: "Alex's iPhone",
          ),
          'web or unknown': (
            lookup: () async => null,
            expected: fallbackDeviceName,
          ),
          'empty': (lookup: () async => '   ', expected: fallbackDeviceName),
        };

    for (final entry in cases.entries) {
      test('uses the fake lookup for ${entry.key}', () async {
        final container = ProviderContainer(
          overrides: [
            deviceNameLookupProvider.overrideWith((ref) => entry.value.lookup),
          ],
        );
        addTearDown(container.dispose);
        expect(
          await container.read(deviceNameProvider.future),
          entry.value.expected,
        );
      });
    }

    test('trims the name without changing dashes', () async {
      final container = ProviderContainer(
        overrides: [
          deviceNameLookupProvider.overrideWith(
            (ref) => () async => '  DESKTOP-AB12CD  ',
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        await container.read(deviceNameProvider.future),
        'DESKTOP-AB12CD',
      );
    });

    test('loads the name once and keeps it', () async {
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          deviceNameLookupProvider.overrideWith(
            (ref) => () async {
              calls++;
              return "Alex's MacBook Pro";
            },
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        await container.read(deviceNameProvider.future),
        "Alex's MacBook Pro",
      );
      expect(
        await container.read(deviceNameProvider.future),
        "Alex's MacBook Pro",
      );
      expect(calls, 1);
    });
  });
}
