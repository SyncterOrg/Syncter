import 'package:freezed_annotation/freezed_annotation.dart';

part 'extract_progress.freezed.dart';
part 'extract_progress.g.dart';

/// Progress state for file extraction / restore operations.
@freezed
abstract class ExtractProgress with _$ExtractProgress {
  const factory ExtractProgress({
    @Default(false) bool active,
    @Default(0) int filesFinished,
    @Default(0) int filesTotal,
    @Default(0) int bytesWritten,
    @Default(0) int bytesTotal,
    @Default('') String currentPath,
  }) = _ExtractProgress;

  const ExtractProgress._();

  factory ExtractProgress.fromJson(Map<String, dynamic> json) =>
      _$ExtractProgressFromJson(json);

  factory ExtractProgress.fromFfiData(Map<String, dynamic> data) {
    return ExtractProgress(
      active: data['active'] as bool? ?? false,
      filesFinished: (data['files_finished'] as num?)?.toInt() ?? 0,
      filesTotal: (data['files_total'] as num?)?.toInt() ?? 0,
      bytesWritten: (data['bytes_written'] as num?)?.toInt() ?? 0,
      bytesTotal: (data['bytes_total'] as num?)?.toInt() ?? 0,
      currentPath: (data['current_path'] as String?)?.trim() ?? '',
    );
  }

  /// Progress fraction 0.0 – 1.0 (bytes-based).
  double get fraction =>
      bytesTotal > 0 ? (bytesWritten / bytesTotal).clamp(0.0, 1.0) : 0.0;
}
