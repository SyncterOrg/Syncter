# Syncter Flutter Client

Flutter client for the Syncter backup application.

## OAuth and secrets

OAuth client IDs and secrets are not compiled into Syncter frontend anymore.

- One-click OAuth is owned by the Go sync backend.
- Optional custom OAuth app credentials are supplied by the user after login and then stored locally / mirrored through the backend.
- Server-managed OAuth credentials belong in `go/.env.server.example`-style environment variables on the Go server, not in app assets.

## Runtime variants

- Native desktop / mobile builds use `APP_VARIANT=native`
- Standalone web uses `APP_VARIANT=web_standalone`
- Embedded web uses `APP_VARIANT=web_embedded`

## Cross-runtime architecture

- `AppRuntime` and `AppRuntimeProfile` are the canonical runtime classification layer.
- `RepositoryCapabilities` centralizes repository availability plus backup and restore UI policy so screens do not duplicate runtime checks.
- `SelectedRepositorySessionFacade` centralizes selected or explicit repository loading, effective remote derivation, and shared connect behavior.
- `FFIRepository` is the stable public repository API, while `repository_transport.dart` contains the runtime-specific transport implementations used underneath.

## Build commands

Use the repository-level build helper from the workspace root:

```bash
./build_variants.sh web-standalone
./build_variants.sh web-embedded-server
./build_variants.sh linux
./build_variants.sh android-apk
```

Run `./build_variants.sh help` to see all supported targets.

## Notes

- `./build_ffi.sh` still builds the native FFI libraries and browser WASM module.
- The embedded web target copies the Flutter web build into `go/cmd/server/embedded_web/` before building the Go server.
