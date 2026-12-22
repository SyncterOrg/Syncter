import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/features/sync/presentation/sync_tone_ui.dart';

void main() {
  for (final width in const [520.0, 342.0]) {
    testWidgets(
      'SyncFactRow aligns value right, label 134 and centres rows at $width',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.dark,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: const ToneGroupCard(
                    children: [
                      SyncFactRow(label: 'Source', value: '~/Pictures/Edits'),
                      SyncFactRow(
                        label: 'Delivery',
                        value: 'workfiles/photo-edits',
                      ),
                      SyncFactRow(label: 'Encryption', value: 'required'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final card = tester.getRect(find.byType(ToneCard));
        final label = tester.getRect(find.text('Source'));
        final value = tester.getRect(find.text('~/Pictures/Edits'));
        final secondLabel = tester.getRect(find.text('Delivery'));
        final secondValue = tester.getRect(
          find.text('workfiles/photo-edits'),
        );
        expect(label.left - card.left, 16);
        expect(label.width, 134);
        expect(card.right - value.right, 16);
        expect(secondLabel.top - label.top, 38);
        expect(value.center.dy, closeTo(label.center.dy, 0.6));
        expect(secondValue.center.dy, closeTo(secondLabel.center.dy, 0.6));
        expect(
          tester.getRect(find.text('Encryption')).center.dy,
          closeTo(tester.getRect(find.text('required')).center.dy, 0.6),
        );
      },
    );
  }
}
