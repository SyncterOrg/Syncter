# Build And Run

## Requirements

- Flutter SDK
- Go toolchain
- platform toolchains for the targets you want to build
- Android NDK for Android FFI builds

## Main build helper

From the repository root:

```bash
./build_variants.sh help
```

Common targets:

```bash
./build_variants.sh web-standalone
./build_variants.sh web-embedded-server
./build_variants.sh server
./build_variants.sh linux
./build_variants.sh android-apk
```

## FFI and Wasm artifacts

`./build_ffi.sh` is responsible for generating:

- native shared libraries such as `librestic_ffi.so` and `librestic_ffi.dylib`
- Windows `restic_ffi.dll`
- the web Wasm module at `frontend/web/syncter_ffi.wasm`
- the Go `wasm_exec.js` runtime shim

The browser bootstrap script is [`frontend/web/syncter_wasm.js`](/frontend/web/syncter_wasm.js).

## Embedded web flow

`./build_variants.sh web-embedded-server` does three things:

1. builds the web client with `APP_VARIANT=web_embedded`
2. copies the generated web assets into [`go/cmd/server/embedded_web/`](/go/cmd/server/embedded_web)
3. builds the Go server binary

## Sync server configuration

The example server environment file is:

- [`go/.env.server.example`](/go/.env.server.example)

Important variables:

- `PORT`
- `JWT_SECRET`
- `DATA_ENCRYPTION_KEY`
- optional provider credentials for server-managed OAuth

## App identifiers

The project has been renamed to Syncter across runtime surfaces:

- Android application ID: `org.syncter.app`
- iOS bundle URL scheme: `syncter://oauth/callback`
- macOS bundle identifier: `org.syncter.app`
- Linux application ID: `org.syncter.app`
- Web app title: `Syncter`
