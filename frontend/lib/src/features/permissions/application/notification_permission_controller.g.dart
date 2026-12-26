// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'notification_permission_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Notification permission state for Settings and permission banners.
///
/// [build] only reads the current state. It never asks for permission:
/// notifications are asked after the first finished backup, after a schedule is
/// saved, or when the person taps the Settings row.

@ProviderFor(NotificationPermissionController)
final notificationPermissionControllerProvider =
    NotificationPermissionControllerProvider._();

/// Notification permission state for Settings and permission banners.
///
/// [build] only reads the current state. It never asks for permission:
/// notifications are asked after the first finished backup, after a schedule is
/// saved, or when the person taps the Settings row.
final class NotificationPermissionControllerProvider
    extends
        $AsyncNotifierProvider<
          NotificationPermissionController,
          NotificationPermissionStatus
        > {
  /// Notification permission state for Settings and permission banners.
  ///
  /// [build] only reads the current state. It never asks for permission:
  /// notifications are asked after the first finished backup, after a schedule is
  /// saved, or when the person taps the Settings row.
  NotificationPermissionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'notificationPermissionControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$notificationPermissionControllerHash();

  @$internal
  @override
  NotificationPermissionController create() =>
      NotificationPermissionController();
}

String _$notificationPermissionControllerHash() =>
    r'a6e1e7ed81b76b6ede5e48b2ffe5a5c97bdfcb14';

/// Notification permission state for Settings and permission banners.
///
/// [build] only reads the current state. It never asks for permission:
/// notifications are asked after the first finished backup, after a schedule is
/// saved, or when the person taps the Settings row.

abstract class _$NotificationPermissionController
    extends $AsyncNotifier<NotificationPermissionStatus> {
  FutureOr<NotificationPermissionStatus> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<NotificationPermissionStatus>,
              NotificationPermissionStatus
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<NotificationPermissionStatus>,
                NotificationPermissionStatus
              >,
              AsyncValue<NotificationPermissionStatus>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
