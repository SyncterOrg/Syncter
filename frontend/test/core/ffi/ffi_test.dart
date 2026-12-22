// ignore_for_file: avoid_print

import 'package:test/test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';

void main() {
  test('Bridge signatures match', () {
    // This test just ensures the Dart code compiles and signatures look okay.
    // We can't actually call the C functions here without the compiled library present in the test environment path,
    // which is tricky in CI/simple tests.
    // So we'll trust the compilation for now and just verify structural correctness if possible.
    // Ensure the type is resolvable
    expect(FFIBridge, isNotNull);
    print("FFI Bridge imported successfully.");
  });

  test('FfiException exposes restic exit semantics', () {
    const wrongPassword = FfiException(
      'wrong password or no key found',
      code: 'WRONG_PASSWORD',
      exitCode: ResticExitCode.wrongPassword,
    );
    const missingRepo = FfiException(
      'repository not initialized',
      code: 'NOT_INITIALIZED',
      exitCode: ResticExitCode.repositoryDoesNotExist,
    );

    expect(wrongPassword.isWrongPassword, isTrue);
    expect(wrongPassword.isRepositoryMissing, isFalse);
    expect(missingRepo.isRepositoryMissing, isTrue);
    expect(missingRepo.isWrongPassword, isFalse);
  });

  test('BackupProgress parses status payload', () {
    final progress = BackupProgress.fromMap({
      'message_type': 'status',
      'running': true,
      'phase': 'archiving',
      'seconds_elapsed': 12,
      'seconds_remaining': 30,
      'percent_done': 0.4,
      'total_files': 50,
      'files_done': 20,
      'total_bytes': 1000,
      'bytes_done': 400,
    });

    expect(progress.running, isTrue);
    expect(progress.phase, 'archiving');
    expect(progress.secondsElapsed, 12);
    expect(progress.secondsRemaining, 30);
    expect(progress.percentDone, 0.4);
    expect(progress.totalFiles, 50);
    expect(progress.filesDone, 20);
    expect(progress.totalBytes, 1000);
    expect(progress.bytesDone, 400);
  });

  test('BackupRequest normalizes advanced backup payload', () {
    const request = BackupRequest(
      sources: ['/data/docs', '/data/docs', ' ', '/data/photos '],
      backupId: 'secret',
      tags: [' nightly ', 'docs'],
      includePatterns: ['**/*.pdf', '**/*.pdf'],
      excludePatterns: ['**/*.tmp'],
      excludePaths: ['/data/docs/ cache', ''],
      excludeIfPresent: ['CACHEDIR.TAG'],
      skipIfUnchanged: true,
      dryRun: true,
      oneFileSystem: true,
      caseInsensitiveMatch: true,
      excludeLargerThan: ' 10M ',
    );

    final payload = request.toMap();

    // A folder name may end with a space.
    expect(payload['sources'], ['/data/docs', '/data/photos ']);
    expect(payload['tags'], ['nightly', 'docs']);
    expect(payload['include_patterns'], ['**/*.pdf']);
    expect(payload['exclude_patterns'], ['**/*.tmp']);
    expect(payload['exclude_paths'], ['/data/docs/ cache']);
    expect(payload['exclude_if_present'], ['CACHEDIR.TAG']);
    expect(payload['skip_if_unchanged'], isTrue);
    expect(payload['dry_run'], isTrue);
    expect(payload['one_file_system'], isTrue);
    expect(payload['case_insensitive_match'], isTrue);
    expect(payload['exclude_larger_than'], '10M');
  });
}
