import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/settings/presentation/licences_screen.dart';

void main() {
  testWidgets('the page lists what the app is made with, and its texts', (
    tester,
  ) async {
    late Map<String, List<String>> licences;
    await tester.runAsync(() async => licences = await loadLicences());
    expect(licences['Syncter']!.single, contains('AFFERO'));
    for (final name in [
      'Go',
      'Inter',
      'github.com/restic/restic',
      'github.com/cloudsoda/sddl',
    ]) {
      expect(licences[name], isNotEmpty, reason: name);
    }

    await tester.pumpWidget(const MaterialApp(home: LicencesScreen()));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    final first = licences.keys.first;
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    expect(find.text(first), findsWidgets);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
