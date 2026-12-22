import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';

class _FakeDetection implements IgnoreDetectionService {
  final calls = <({bool recursive, List<String> paths})>[];
  final results = <IgnoreDetectionResult>[];
  Completer<IgnoreDetectionResult>? Function(List<String> paths)? gateFor;

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async {
    calls.add((recursive: recursive, paths: paths));
    final gate = gateFor?.call(paths);
    if (recursive && gate != null) {
      return gate.future;
    }
    if (results.isEmpty) return const IgnoreDetectionResult.empty();
    return results.removeAt(0);
  }

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async {
    calls.add((recursive: false, paths: files));
    if (results.isEmpty) return const IgnoreDetectionResult.empty();
    return results.removeAt(0);
  }
}

void main() {
  test('in a browser no folder path is checked', () async {
    for (final variant in [AppVariant.webStandalone, AppVariant.webEmbedded]) {
      final service = AppIgnoreDetectionService(variant: variant);
      expect(
        await service.detectPaths(['/srv/data']),
        const IgnoreDetectionResult.empty(),
      );
    }
  });

  test('checks the top level first, then the background subfolders', () async {
    final service = _FakeDetection()
      ..results.addAll(const [
        IgnoreDetectionResult(hasGitignore: true),
        IgnoreDetectionResult(hasGitignore: true, hasStignore: true),
      ]);
    final container = ProviderContainer(
      overrides: [ignoreDetectionServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    const query = IgnoreDetectionQuery.folders(['/data/Documents']);
    final sub = container.listen(
      ignoreDetectionControllerProvider(query),
      (_, _) {},
    );
    addTearDown(sub.close);

    final first = await container.read(
      ignoreDetectionControllerProvider(query).future,
    );
    expect(first.phase, IgnoreDetectionPhase.topLevel);
    expect(first.result.hasGitignore, isTrue);
    expect(first.result.hasStignore, isFalse);
    expect(service.calls.first.recursive, isFalse);

    await Future<void>.delayed(Duration.zero);
    final second = container.read(ignoreDetectionControllerProvider(query));
    expect(second.value?.phase, IgnoreDetectionPhase.complete);
    expect(second.value?.result.hasStignore, isTrue);
    expect(service.calls.map((call) => call.recursive), [false, true]);
  });

  test('a stale background result never reaches a new folder list', () async {
    final gate = Completer<IgnoreDetectionResult>();
    final service = _FakeDetection()
      ..results.add(const IgnoreDetectionResult(hasGitignore: true))
      ..gateFor = (paths) => paths.first == '/data/Old' ? gate : null;
    final container = ProviderContainer(
      overrides: [ignoreDetectionServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    const oldQuery = IgnoreDetectionQuery.folders(['/data/Old']);
    final oldSub = container.listen(
      ignoreDetectionControllerProvider(oldQuery),
      (_, _) {},
    );
    await container.read(ignoreDetectionControllerProvider(oldQuery).future);
    oldSub.close();

    service.results.addAll(const [
      IgnoreDetectionResult(hasStignore: true),
      IgnoreDetectionResult(hasStignore: true),
    ]);
    const newQuery = IgnoreDetectionQuery.folders(['/data/New']);
    final newSub = container.listen(
      ignoreDetectionControllerProvider(newQuery),
      (_, _) {},
    );
    addTearDown(newSub.close);
    final fresh = await container.read(
      ignoreDetectionControllerProvider(newQuery).future,
    );
    expect(fresh.result.hasGitignore, isFalse);
    expect(fresh.result.hasStignore, isTrue);

    // The old background scan answers late; it must not overwrite the new
    // folder list's state.
    gate.complete(
      const IgnoreDetectionResult(hasGitignore: true, hasStignore: true),
    );
    await Future<void>.delayed(Duration.zero);
    final after = container.read(ignoreDetectionControllerProvider(newQuery));
    expect(after.value?.result.hasGitignore, isFalse);
    expect(after.value?.result.hasStignore, isTrue);
  });

  test('uploaded files answer in one complete call', () async {
    final service = _FakeDetection()
      ..results.add(const IgnoreDetectionResult(hasGitignore: true));
    final container = ProviderContainer(
      overrides: [ignoreDetectionServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    const query = IgnoreDetectionQuery.uploadedFiles([
      'Documents/.gitignore',
      'Documents/a.txt',
    ]);
    final state = await container.read(
      ignoreDetectionControllerProvider(query).future,
    );
    expect(state.phase, IgnoreDetectionPhase.complete);
    expect(state.result.hasGitignore, isTrue);
    expect(service.calls, hasLength(1));
  });
}
