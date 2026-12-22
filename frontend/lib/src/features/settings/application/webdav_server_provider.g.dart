// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'webdav_server_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The read-only WebDAV server of this app, or null while it is off. The
/// engine runs one at a time, and it keeps running after the backup's page is
/// closed, so its address and the way to stop it live here.

@ProviderFor(WebDavServer)
final webDavServerProvider = WebDavServerProvider._();

/// The read-only WebDAV server of this app, or null while it is off. The
/// engine runs one at a time, and it keeps running after the backup's page is
/// closed, so its address and the way to stop it live here.
final class WebDavServerProvider
    extends $NotifierProvider<WebDavServer, WebDavSession?> {
  /// The read-only WebDAV server of this app, or null while it is off. The
  /// engine runs one at a time, and it keeps running after the backup's page is
  /// closed, so its address and the way to stop it live here.
  WebDavServerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'webDavServerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$webDavServerHash();

  @$internal
  @override
  WebDavServer create() => WebDavServer();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WebDavSession? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WebDavSession?>(value),
    );
  }
}

String _$webDavServerHash() => r'd6b2899795129bd9f9f37b1b97bfbc5cdc229129';

/// The read-only WebDAV server of this app, or null while it is off. The
/// engine runs one at a time, and it keeps running after the backup's page is
/// closed, so its address and the way to stop it live here.

abstract class _$WebDavServer extends $Notifier<WebDavSession?> {
  WebDavSession? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<WebDavSession?, WebDavSession?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<WebDavSession?, WebDavSession?>,
              WebDavSession?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
