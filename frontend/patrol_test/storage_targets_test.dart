import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';

import 'support/app_driver.dart';

void main() {
  patrolTest(
    'creates a repository against the real MinIO S3 target',
    ($) async {
      await runObservedPatrolJourney($, 's3-real-target', () async {
        await launchSyncter($);
        await openProvider($, 's3');

        await $(AppTestKeys.connectionField('s3-provider')).tap();
        await $('MinIO').tap();
        await enterAppText(
          $,
          AppTestKeys.connectionField('url'),
          'http://localhost:19000',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('access-key'),
          'minioadmin',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('secret-key'),
          'minioadmin',
        );
        await submitConnection($);

        final suffix = DateTime.now().microsecondsSinceEpoch;
        await createRepository($, path: 'syncter-e2e/patrol-$suffix');
        expect($('Repositories'), findsWidgets);
      });
    },
    timeout: const Timeout(Duration(minutes: 5)),
    tags: const ['target', 's3'],
  );

  patrolTest(
    'creates a repository against the real OpenSSH SFTP target',
    ($) async {
      await runObservedPatrolJourney($, 'sftp-real-target', () async {
        await launchSyncter($);
        await openProvider($, 'sftp');

        await enterAppText($, AppTestKeys.connectionField('host'), 'localhost');
        await enterAppText($, AppTestKeys.connectionField('port'), '12222');
        await enterAppText(
          $,
          AppTestKeys.connectionField('username'),
          'backup-user',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('password'),
          'backup123',
        );
        await submitConnection($);

        final suffix = DateTime.now().microsecondsSinceEpoch;
        await createRepository($, path: 'patrol-$suffix');
        expect($('Repositories'), findsWidgets);
      });
    },
    timeout: const Timeout(Duration(minutes: 5)),
    tags: const ['target', 'sftp'],
  );

  patrolTest(
    'creates a repository against the real Samba SMB target',
    ($) async {
      await runObservedPatrolJourney($, 'smb-real-target', () async {
        await launchSyncter($);
        await openProvider($, 'smb');

        await enterAppText($, AppTestKeys.connectionField('host'), 'localhost');
        await enterAppText($, AppTestKeys.connectionField('port'), '1445');
        await enterAppText(
          $,
          AppTestKeys.connectionField('username'),
          'backup-user',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('domain'),
          'WORKGROUP',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('password'),
          'backup123',
        );
        await submitConnection($);

        final suffix = DateTime.now().microsecondsSinceEpoch;
        await createRepository($, path: 'backup/patrol-$suffix');
        expect($('Repositories'), findsWidgets);
      });
    },
    timeout: const Timeout(Duration(minutes: 5)),
    tags: const ['target', 'smb'],
  );

  patrolTest(
    'creates a repository against the real WebDAV target',
    ($) async {
      await runObservedPatrolJourney($, 'webdav-real-target', () async {
        await launchSyncter($);
        await openProvider($, 'webdav');

        await enterAppText(
          $,
          AppTestKeys.connectionField('url'),
          'http://localhost:18082',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('username'),
          'webdav-user',
        );
        await enterAppText(
          $,
          AppTestKeys.connectionField('password'),
          'webdav123',
        );
        await submitConnection($);

        final suffix = DateTime.now().microsecondsSinceEpoch;
        await createRepository($, path: 'patrol-$suffix');
        expect($('Repositories'), findsWidgets);
      });
    },
    timeout: const Timeout(Duration(minutes: 5)),
    tags: const ['target', 'webdav'],
  );
}
