import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'files_clock.g.dart';

/// The time Files shows as "now" (Today, Yesterday, the restore name's year).
/// Tests override it, so no expectation depends on the day they run.
@riverpod
DateTime Function() filesClock(Ref ref) => DateTime.now;
