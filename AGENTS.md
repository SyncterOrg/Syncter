# Syncter Agent Instructions

This file defines the coding conventions, architecture rules, and best practices
for the Syncter Flutter frontend. Every agent MUST follow these rules when
generating, editing, or reviewing code.

---

## Every Change

[CONTRIBUTING.md](CONTRIBUTING.md) is the source of truth for commits, pull
requests and checks, also outside the Flutter app. For an agent, this comes on top:

- Leave uncommitted edits that are not yours as they are, and out of your commits.
- Make one change per commit. Formatting and dependency updates get their own.
- Never commit secrets, real mail addresses, personal data or built binaries.
- `restic-fork/` is a submodule (BSD-2-Clause) and `forks/` holds a patch (MIT).
  Change them only when the task is about them.
- Fill in every section of the pull request template. Tick only what you did.
- Follow the [AI policy](AI_POLICY.md). The person who commits answers for the
  change: put no "Co-Authored-By" or "Generated with" line for a tool in a commit,
  a pull request or a release.
- Say what you did not check. Something works on a device or with a storage
  service only after you tried it there.

---

## 0. Regenerate Before Testing (MANDATORY)

Generated artifacts are **not** source of truth. Platform FFI/Wasm outputs are
git-ignored; some Dart `*.g.dart` files are tracked for reproducible builds but
must still be regenerated. After any change — and **before** running analyzer,
unit/widget tests, integration tests, or release builds — regenerate everything
affected:

```bash
cd /path/to/Syncter
./regen_all.sh
```

Equivalent manual sequence:

```bash
(cd frontend && flutter pub get)

./build_ffi.sh macos          # macOS only; linux or windows on those hosts
./build_ios_ffi.sh            # macOS only
./build_ffi.sh android
./build_ffi.sh web

(cd frontend && dart run build_runner build)
```

Rules:

- **MUST** run the regeneration step before `flutter analyze`, `flutter test`,
  `flutter drive`, Appium, or any platform build.
- **MUST** rebuild the affected platform after regenerating FFI:
  - macOS: `flutter build macos --debug` (the Xcode **Embed FFI** phase signs
    the dylib) and verify with `codesign --verify --deep --strict`.
  - Android: `./build_ffi.sh android`, then rebuild APK/AAB; never test a stale
    `jniLibs` tree.
  - iOS: `./build_ios_ffi.sh`, then rebuild/reinstall the simulator/device app;
    never test a stale static archive.
  - Web: `./build_ffi.sh web`, then `flutter build web`; never test a stale
    `syncter_ffi.wasm` or `wasm_exec.js`.
- **MUST** rerun generated-code-dependent tests when `*.g.dart` output changes.
- **MUST NOT** hand-edit generated files (`*.g.dart`, `*.freezed.dart`, Wasm,
  `.so`, `.dylib`, `.a`) to work around a failure; fix the source/generator.
- If a generator fails, stop and report it — do not proceed with stale
  artifacts.

Quick full verification after regeneration:

```bash
cd frontend
dart format .
flutter analyze
flutter test

cd ../go
go vet ./cmd/... ./internal/... ./tests/accounts
go test -timeout 40m ./cmd/... ./internal/... ./tests/accounts
```

Platform E2E commands are in `docs/platform-e2e.md`; signing details are in
`docs/signing.md`.

---

## 1. State Management – Riverpod

### 1.1 Provider Patterns

| State Type              | Preferred Provider         | Example                                        |
|-------------------------|----------------------------|-------------------------------------------------|
| Async with methods      | `@riverpod` `AsyncNotifier` | `ConnectController`, `RestoreController`       |
| Sync with methods       | `@riverpod` `Notifier`      | `ExtractProgressController`                    |
| Read-only async data    | `FutureProvider` or `@riverpod` function | `repositoriesProvider`          |
| Service singleton       | `Provider`                   | `authRepositoryProvider`                        |
| Parameterized query     | `.family` modifier           | `repositorySnapshotsProvider(repository)`       |
| Streaming data          | `StreamProvider` (preferred over Timer polling) |                            |

### 1.2 Rules

- **MUST** use `@riverpod` annotation + code generation (riverpod_generator) for all new providers.
- **MUST NOT** use `ref.read` or `ref.watch` inside `dispose()` — cache anything needed in `initState`.
- **MUST** use `ref.onDispose()` in `build()` for Timer/StreamSubscription cleanup.
- **MUST** prefer `AsyncNotifier<T>` over `Notifier<AsyncValue<T>>` (unwraps the nesting).
- **MUST** use `AsyncValue.guard()` around `state = await AsyncValue.guard(() => ...)` for error boundaries in notifier methods.
- **SHOULD** use `.autoDispose` for transient data (e.g., snapshot listings, conflict counts) that doesn't need to survive across screens.
- **SHOULD** prefer `ref.listenManual` in `initState` over `ref.listen` in `build` for lifecycle-sensitive listeners (the latter re-registers on every rebuild).
- **SHOULD NOT** use `ref.invalidate` more than once per provider per logical operation — batch related invalidations together to avoid cascade rebuilds.

### 1.3 Race Condition Prevention

```dart
// DO: Guard async operations with a flag.
class MyNotifier extends Notifier<MyState> {
  bool _busy = false;

  Future<void> doSomething() async {
    if (_busy) return;
    _busy = true;
    try {
      // async work
    } finally {
      _busy = false;
    }
  }
}

// DO: Cancel before restart.
_stop();
_timer = Timer.periodic(duration, (_) => unawaited(_poll()));
```

### 1.4 Testing

- **MUST** use `ProviderScope.overrides` to swap real providers with mocks/fakes in tests.
- **MUST** test each notifier's state transitions (loading → data, loading → error).
- **SHOULD** use `ProviderContainer` directly for unit tests without widget tree overhead.
- **SHOULD** verify that `ref.onDispose` callbacks clean up timers and subscriptions.

```dart
// Typical notifier unit test:
final container = ProviderContainer(overrides: [
  myServiceProvider.overrideWithValue(mockService),
]);
addTearDown(container.dispose);

final notifier = container.read(myNotifierProvider.notifier);
await notifier.performAction();
expect(container.read(myNotifierProvider), isA<AsyncData<List<String>>>());
```

---

## 2. SOLID Principles

### 2.1 Single Responsibility

| Layer          | Responsibility                           | Location Pattern                     |
|----------------|------------------------------------------|--------------------------------------|
| **Service**    | Data access, network, DB, cache          | `features/{feature}/data/*.dart`     |
| **Controller** | State management, business logic         | `features/{feature}/application/*.dart` |
| **Screen**     | Layout, rebuild logic, user interaction  | `features/{feature}/presentation/*.dart` |
| **Domain**     | Plain data classes, value objects        | `features/{feature}/domain/*.dart`   |

- Services MUST NOT hold widget state.
- Controllers MUST NOT contain UI layout code.
- Screens MUST limit themselves to `ref.watch()` calls and widget trees — move complex logic into controllers.

### 2.2 Open/Closed

- Prefer **provider overrides** (inheritance + composition) over conditionals inside a service.
- Inject configuration via provider, not via global constants.

### 2.3 Liskov Substitution

- Interfaces (abstract classes) used by controllers SHOULD accept fakes in tests.
- Every service dependency in a controller MUST be substitutable via provider override.

### 2.4 Interface Segregation

- Split large services into focused abstractions (e.g., `SyncPreferencesReader` vs `SyncPreferencesWriter`)
  only when the controller truly needs only a subset.
- For small projects, keep single service classes but use `@visibleForTesting` for test-only seams.

### 2.5 Dependency Inversion

- Controllers depend on **abstractions** (service classes), not concrete platform APIs.
- FFI calls are wrapped in service classes (`FFIRepository`, `OAuthService`).
- Use `Provider` to inject: `ref.read(myServiceProvider)` in controllers.

---

## 3. Code Structure & Conventions

### 3.1 File Layout per Feature

```
features/{feature}/
├── application/    # Controllers, notifiers, providers
├── data/           # Services, repositories, data sources
├── domain/         # Entities, value objects, enums
└── presentation/   # Screens, widgets
```

### 3.2 Naming

| Artifact              | Pattern                            | Example                      |
|-----------------------|------------------------------------|------------------------------|
| Provider constant     | `camelCaseProvider`                | `authControllerProvider`     |
| Controller class      | `PascalCase` + `Controller`        | `AuthController`             |
| Service class         | `PascalCase` + `Service`           | `AuthService`                |
| Screen widget         | `PascalCase` + `Screen`            | `DashboardScreen`            |
| Domain model          | `PascalCase`                       | `RepositoryConfig`           |
| Generated file        | `{source}.g.dart`                  | `auth_controller.g.dart`     |

### 3.3 Imports

- Order: dart: → package: → relative (../) — one blank line between groups.
- Prefer relative imports within `lib/src/`.
- Avoid `export` barrels — explicit imports make dependencies traceable.

### 3.4 Immutability

- State classes MUST be immutable (`const` constructors, `copyWith` methods, `@immutable` annotation).
- Prefer `freezed` for complex data classes.
- Never mutate `state` directly — always assign a new value.

---

## 4. Error Handling

### 4.1 Controller / Notifier

```dart
// DO: Wrap async operations in AsyncValue.guard.
state = await AsyncValue.guard(() => _service.doSomething());

// DO: Catch specific exceptions, not Exception.
on FfiException catch (e, st) {
  state = AsyncError(e, st);
}
```

### 4.2 UI

```dart
// DO: Use AsyncValue.when for exhaustive handling.
ref.watch(myProvider).when(
  data: (value) => MyWidget(data: value),
  loading: () => const Center(child: CircularProgressIndicator()),
  error: (e, _) => ErrorWidget(e.toString()),
);

// DO: Use ref.listen for side effects (snackbars, navigation).
ref.listen(myProvider, (prev, next) {
  next.whenOrNull(error: (e, _) => _showErrorSnackbar(e));
});
```

---

## 5. Debugging

### 5.1 ProviderObserver

The app ships with `SyncterRiverpodObserver` attached to the root `ProviderScope`
in debug mode (see `lib/main.dart`). It logs every provider state change to the
console. Use it freely during development — it's stripped by the compiler in
release builds.

### 5.2 Logging

- Use `debugPrint()` (not `print()`) for debug logging.
- Use structured prefixes: `[AuthController]`, `[OAuthService]`, etc.
- Never log passwords, tokens, secrets, or PII. Mask values with helper:

```dart
String _mask(String? value, {int visible = 8}) {
  if (value == null || value.isEmpty) return '<empty>';
  if (value.length <= visible) return value;
  return '${value.substring(0, visible)}...';
}
```

---

## 6. Race Conditions – Concrete Checklist

- [ ] Every async notifier method has a `_busy` / `_inFlight` guard (or equivalent).
- [ ] Timers are created AFTER cancelling any existing instance.
- [ ] `ref.onDispose()` is registered at the top of `build()` to cancel timers and subscriptions.
- [ ] `StreamSubscription` is stored in a field and explicitly cancelled.
- [ ] Fire-and-forget calls (`unawaited()`) have internal try/catch that logs errors.
- [ ] Batch `ref.invalidate()` calls are grouped in a single logical block (no interleaved awaits).

---

## 7. Testing Patterns

| Test Type                | Approach                                           |
|--------------------------|----------------------------------------------------|
| Notifier unit test       | `ProviderContainer` + overrides, call methods      |
| Service unit test        | Constructor injection, test against fakes          |
| Widget test              | `ProviderScope` wrapping, pumpWidget               |
| Integration test         | Full app with real services or integration fakes   |

### 7.1 Service Testability

Every service class SHOULD:
1. Accept all dependencies via constructor (no `static` methods, no global singletons).
2. Be overridable via `Provider` in a `ProviderScope.overrides`.
3. Expose `@visibleForTesting` constructors or factory methods when needed.

```dart
class MyService {
  final AppDatabase _db;

  MyService(this._db);  // ← injectable

  // For testing convenience:
  @visibleForTesting
  factory MyService.test({
    AppDatabase? db,
  }) => MyService(db ?? MockAppDatabase());
}
```

---

## 8. Riverpod 3 Names

| Never use                        | Use                                 |
|----------------------------------|-------------------------------------|
| `ScopedProvider`                 | `Provider` (auto-scoped by default) |
| `StateNotifierProvider`          | `NotifierProvider` / `@riverpod`    |
| `ChangeNotifierProvider`         | `NotifierProvider`                  |
| `context.read` / `context.watch` | `ref.read` / `ref.watch`            |
| `ProviderListener`               | `ref.listen`                        |

---

## 9. Dependency Rules

```
UI Screens ──watch──> Controllers ──read──> Services ──watch──> Database / FFI / HTTP
      │                    │
      └──── listen ────────┘
```

- Screens `watch` providers and `listen` for side effects.
- Controllers `read` services (never `watch` — they subscribe via explicit provider reads).
- Services `watch` other service providers for composition.
- Services MUST NOT import anything from `presentation/` or `application/`.
- Controllers MUST NOT import anything from `presentation/`.
