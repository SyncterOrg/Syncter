import '../../../core/ffi/drive_bridge.dart';
import '../domain/drive_models.dart';

/// Drive operations. The app calls these; the engine does the work.
abstract class DriveService {
  Future<DriveStatus> status();
  Future<DriveStatus> start();
  Future<DriveStatus> stop();
  Future<DriveStatus> rename(String name);
  Future<DriveMountResult> mount();
  Future<DriveWindowsLimit> windowsLimit();
  Future<DriveFixResult> windowsLimitFix();
}

/// Calls the engine's drive exports through the FFI bridge.
class EngineDriveService implements DriveService {
  const EngineDriveService();

  Future<Map<String, dynamic>> _call(String method) async =>
      _data(await invokeDrive(method));

  Map<String, dynamic> _data(Map<String, dynamic> envelope) {
    if (envelope['success'] == true) {
      return Map<String, dynamic>.from(envelope['data'] as Map? ?? const {});
    }
    throw DriveException(envelope['code'] as String? ?? 'UNKNOWN');
  }

  @override
  Future<DriveStatus> status() async =>
      DriveStatus.fromJson(await _call('status'));

  @override
  Future<DriveStatus> start() async =>
      DriveStatus.fromJson(await _call('start'));

  @override
  Future<DriveStatus> stop() async => DriveStatus.fromJson(await _call('stop'));

  @override
  Future<DriveStatus> rename(String name) async =>
      DriveStatus.fromJson(_data(await invokeDriveRename(name)));

  @override
  Future<DriveMountResult> mount() async =>
      DriveMountResult.fromJson(await _call('mount'));

  @override
  Future<DriveWindowsLimit> windowsLimit() async =>
      DriveWindowsLimit.fromJson(await _call('windowsLimit'));

  @override
  Future<DriveFixResult> windowsLimitFix() async => DriveFixResult.parse(
    (await _call('windowsLimitFix'))['result'] as String?,
  );
}
