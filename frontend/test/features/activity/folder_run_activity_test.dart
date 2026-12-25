import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';

void main() {
  group('folderRunStats', () {
    test('reads the exact totals beside the capped lists', () {
      final stats = folderRunStats(
        jsonEncode({
          'skipped_count': 250,
          'skipped': [
            {'path': '/Users/me/Work/draft.docx', 'reason': 'missing'},
          ],
          'ignore_problems_count': 300,
          'ignore_problems': [
            {
              'file': '/Users/me/Work/.stignore',
              'kind': 'invalid_line',
              'line': 3,
            },
            {'file': '/Users/me/Work/.gitignore', 'kind': 'unreadable'},
          ],
        }),
      );
      expect(stats.skippedCount, 250);
      expect(stats.skipped, hasLength(1));
      expect(stats.problemCount, 300);
      expect(stats.problems, hasLength(2));
    });

    test('falls back to the list lengths without the count keys', () {
      final stats = folderRunStats(
        jsonEncode({
          'skipped': [
            {'path': '/Users/me/Work/draft.docx', 'reason': 'missing'},
          ],
          'ignore_problems': [
            {'file': '/Users/me/Work/.stignore', 'kind': 'unreadable'},
          ],
        }),
      );
      expect(stats.skippedCount, 1);
      expect(stats.problemCount, 1);
    });

    test('malformed stats give empty counts', () {
      final stats = folderRunStats('{not json');
      expect(stats.skippedCount, 0);
      expect(stats.problemCount, 0);
      expect(stats.skipped, isEmpty);
      expect(stats.problems, isEmpty);
    });
  });

  group('folderRunActivityItem', () {
    const startedAt = 1797442800000; // 2026-12-16 09:40 UTC

    ActivityFeedItem stopped({required String errorMessage}) =>
        folderRunActivityItem(
          id: 'run-1',
          pairId: 'pair-1',
          status: 'failed',
          startedAt: startedAt,
          finishedAt: startedAt + 60000,
          errorMessage: errorMessage,
          pairName: 'Documents mirror',
          sourceFolder: 'Documents',
          destinationFolder: 'Backup',
          stats: folderRunStats('{}'),
        );

    test("the read case reads “Documents mirror · Can't read Documents”", () {
      final item = stopped(
        errorMessage:
            'SOURCE_UNREADABLE: source folder cannot be read: '
            '/Users/me/Documents (permission)',
      );
      expect(item.title, 'Sync stopped');
      expect(item.subtitle, "Documents mirror · Can't read Documents");
      expect(item.role, ToneRole.rose);
      expect(item.icon, 'refresh-cw');
      // It stays a history row: the Activity lead card is for a failed
      // backup job (the design draws the stopped sync as a row).
      expect(item.bad, isFalse);
      expect(item.pairId, 'pair-1');
      expect(item.detail, 'Documents mirror');
    });

    test("the write case reads “Documents mirror · Can't write Backup”", () {
      final item = stopped(
        errorMessage:
            'DEST_PERMISSION_DENIED: destination folder cannot be written: '
            'workfiles/Backup',
      );
      expect(item.title, 'Sync stopped');
      expect(item.subtitle, "Documents mirror · Can't write Backup");
      expect(item.role, ToneRole.rose);
      expect(item.icon, 'refresh-cw');
    });

    test('a run into the storage of a backup says so', () {
      final item = stopped(
        errorMessage:
            'BACKUP_STORAGE: the destination folder is in the storage of a '
            'backup or holds one',
      );
      expect(item.title, 'Sync stopped');
      expect(item.subtitle, 'Documents mirror · A backup is stored there');
      expect(item.role, ToneRole.rose);
      expect(item.openPairPage, isTrue);
    });

    test('a run that only skipped files reads “N files skipped”', () {
      final item = folderRunActivityItem(
        id: 'run-2',
        pairId: 'pair-1',
        status: 'success',
        startedAt: startedAt,
        finishedAt: startedAt + 60000,
        errorMessage: null,
        pairName: 'Documents mirror',
        stats: folderRunStats(
          jsonEncode({
            'skipped_count': 3,
            'skipped': [
              {'path': '/Users/me/Documents/draft.docx', 'reason': 'missing'},
            ],
          }),
        ),
      );
      expect(item.title, 'Completed with warnings');
      expect(item.subtitle, 'Documents mirror · 3 files skipped');
      expect(item.role, ToneRole.amber);
      expect(item.skippedCount, 3);
      expect(item.skipped, hasLength(1));
    });

    test('a run with both combines the exact totals', () {
      final item = folderRunActivityItem(
        id: 'run-3',
        pairId: 'pair-1',
        status: 'success',
        startedAt: startedAt,
        finishedAt: startedAt + 60000,
        errorMessage: null,
        pairName: 'Work files',
        stats: folderRunStats(
          jsonEncode({
            'skipped_count': 3,
            'skipped': [
              {'path': '/Users/me/Documents/draft.docx', 'reason': 'missing'},
            ],
            'ignore_problems_count': 3,
            'ignore_problems': [
              {'file': '/Users/me/Documents/.stignore', 'kind': 'unreadable'},
            ],
          }),
        ),
      );
      expect(item.title, 'Completed with warnings');
      expect(item.subtitle, 'Work files · 3 skipped · 3 warnings');
    });

    test('problems alone read “N ignore-file problems”', () {
      final item = folderRunActivityItem(
        id: 'run-4',
        pairId: 'pair-1',
        status: 'success',
        startedAt: startedAt,
        finishedAt: startedAt + 60000,
        errorMessage: null,
        pairName: 'Work files',
        stats: folderRunStats(
          jsonEncode({
            'ignore_problems_count': 250,
            'ignore_problems': [
              {'file': '/Users/me/Documents/.stignore', 'kind': 'unreadable'},
            ],
          }),
        ),
      );
      expect(item.subtitle, 'Work files · 250 ignore-file problems');
    });
  });
}
