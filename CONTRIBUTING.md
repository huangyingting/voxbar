# Contributing to VoxBar

This guide takes you from a fresh clone to green tests, and covers what CI checks before anything is merged or released.

## The repository

| Path | What |
| --- | --- |
| `app/` | The Flutter app (Windows, macOS, Linux, Android, iOS). `app/native/` holds the C speech shims; `app/scripts/` builds them; `app/scripts/ci/` holds what CI runs. |
| `server/` | VoxBar Cloud, in Go. `server/deploy/prometheus/` has the alert rules. |
| `docs/` | Architecture, UI spec, operations, releasing, legal ([index](docs/README.md)). |
| `.github/workflows/` | CI and release (`ci_and_release.yml`), the Release PR, deploying VoxBar Cloud, CodeQL, the dependency watch, Dependabot auto-merge. |

## Setting up

- **Flutter 3.50.3**, the version CI pins (`FLUTTER_VERSION` in `ci_and_release.yml`). Run Flutter commands from `app/`.
- **Go 1.27** for `server/`.
- **Linux**: `sudo apt-get install libsqlite3-dev clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev ffmpeg`, plus `pulseaudio-utils` to record.
- **Windows**: Visual Studio 2022 with *Desktop development with C++*.
- **macOS / iOS**: Xcode. The macOS app is Apple Silicon only.
- **Android**: Android SDK and NDK, Java 17.

```bash
cd app
flutter pub get
flutter run            # the app, on this machine
```

The app runs without the speech libraries. Transcription then says what's missing.

## Speech libraries

The two shims (`voxbar_sherpa`, `voxbar_crispasr`) are built against prebuilt sherpa-onnx and CrispASR releases. Their versions are set in one place, [`app/native/versions.env`](app/native/versions.env). CI builds with the same scripts:

| Platform | Command (from `app/`) | Result |
| --- | --- | --- |
| Linux | `scripts/build_native_runtimes.sh linux` | `build/native/`. `VOXBAR_LINUX_NATIVE_DIR=build/native flutter build linux` bundles it. |
| macOS | `scripts/build_native_runtimes.sh macos` | `build/native/`. Copy it into `VoxBar.app/Contents/Frameworks`. |
| iOS | `scripts/build_native_runtimes.sh ios` | `build/native-ios/`. `scripts/ci/ios_frameworks.sh` wraps them into `Runner.app`. |
| Windows | `powershell -File scripts\build_native_runtimes.ps1` | `windows\native_libs\`, bundled by every `flutter build windows`. |
| Android | `scripts/build_android_native.sh arm64-v8a x86_64` | `android/app/src/main/jniLibs/`. |

To move to a new sherpa-onnx or CrispASR release, change `versions.env` and let CI build every platform. The weekly [dependency watch](.github/workflows/dependency-watch.yml) opens an issue when a newer release is out.

## Tests

### Layout

| Folder | What | Runs |
| --- | --- | --- |
| `test/data` | Database, catalogs, notices | everywhere |
| `test/services` | Services (pipeline, AI routing, cloud API, MCP, sync…) | everywhere |
| `test/state` | Controllers and whole-app flows on a real database | everywhere |
| `test/ui` | Widgets, layout, design lint, translations | everywhere |
| `test/golden` | Screenshots at phone and desktop sizes (tag `golden`) | Linux |
| `test/native` | Real speech libraries and models (tag `native`; the benchmark also `benchmark`) | skip without them, except in CI |
| `test/eval` | Accuracy evaluations and live cloud checks (tag `eval`); each file says what it needs | opt in |
| `test/support` | Shared helpers, such as `native_env.dart` | — |

### Running them

```bash
cd app
flutter analyze --fatal-infos
flutter test                          # all; native tests skip without libraries and models
flutter test --exclude-tags golden    # on Windows and macOS: goldens are made on Linux
flutter test test/services/mcp_server_test.dart   # one file
```

**Native tests** need the shims and the models. They use the app's own model layout:

```bash
scripts/build_native_runtimes.sh linux             # → build/native
scripts/fetch_test_models.sh ~/voxbar-test-models  # ~1.8 GB, from VoxBar's model mirror
VOXBAR_MODELS_DIR=~/voxbar-test-models flutter test --tags native --concurrency 1
```

- `VOXBAR_NATIVE_LIB_DIR` picks another library folder, such as a release bundle's `lib/`.
- `VOXBAR_REQUIRE_NATIVE=1` turns every skip into a failure, as CI does.
- The real-time benchmark also needs `VOXBAR_BENCH=1`; it takes as long as the speech it replays.
- **Accuracy in meetings**: `app/tool/meeting_eval/prepare.py` turns AliMeeting (Chinese) and AMI (English) into 10-minute meetings with reference transcripts; `VOXBAR_BENCH=1 VOXBAR_MEETING_DIR=… flutter test test/eval/meeting_eval_test.dart` runs them through the app's import path and prints CER/WER, speaker error and domain-term recall per meeting (the file's header lists the options). A change to speech detection, recognition or speakers should come with its numbers before and after.

**Goldens.** After an intended visual change, on Linux, run `flutter test --update-goldens --tags golden`, then look at the new images in `test/golden/goldens/` before committing them.

**Android on an emulator.** Start an emulator, then `scripts/ci/android_smoke.sh build/app/outputs/flutter-apk/app-x86_64-release.apk`. `tool/android_stt/` feeds speech into the emulator's microphone. `tool/battery/android_battery.sh` measures a phone's battery use while recording ([docs/PERFORMANCE.md](docs/PERFORMANCE.md)).

**Server.**

```bash
cd server
go test ./...                       # in-memory store
VOXBAR_TEST_DATABASE_URL=postgres://… go test ./...   # and Postgres
```

`docker compose up --build` runs the server with Postgres locally.

### Writing tests

- Put a test in the folder of the code it tests, and name groups after what they test.
- Native tests get libraries and models from `NativeEnv` (`test/support/native_env.dart`), skip with `NativeEnv.skipUnless(...)`, and start with `@Tags(['native'])`.
- New user-facing text goes through `tx()` and needs a Chinese translation (`test/ui/translations_test.dart` checks).
- UI uses the `Vb*` components and theme tokens (`test/ui/design_system_test.dart` checks; see [docs/UI_DESIGN_SPEC.md](docs/UI_DESIGN_SPEC.md)).
- A new speech model or native library needs a notice in `app/lib/data/third_party_notices.dart` and `THIRD_PARTY_NOTICES.md` (`test/data/third_party_notices_test.dart` checks), and must be downloaded from VoxBar's model mirror.

## Lint

CI's *Lint* job runs these; run them before pushing:

```bash
cd app && dart format lib test tool && flutter analyze --fatal-infos
cd server && gofmt -w . && go vet ./...
shellcheck -S warning app/scripts/*.sh app/scripts/ci/*.sh
python3 -I app/scripts/ci/check_docs.py      # from the repository root: doc links
```

## Branches, commits and pull requests

- **Branches.** Work on `dev`, by pushing to it or with a pull request into it. `main` only receives the Release PR; merging it releases ([docs/RELEASING.md](docs/RELEASING.md)). Every green push to `dev` updates the nightly.
- **Commit messages follow [Conventional Commits](https://www.conventionalcommits.org)**, because they decide the next version and group the release notes:
  - `feat(app): …` is a new capability (minor release);
  - `fix(server): …` is a bug fix (patch);
  - `perf:`, `docs:`, `test:`, `ci:`, `build:`, `refactor:` and `chore:` are everything else (patch);
  - `!` after the type, or a `BREAKING CHANGE:` line, is an incompatible change (major).

  Scopes in use: `app`, `server`, `native`, `ci`, `docs`. The subject says what changed. The body says why. Close the issue with `fixes #N`.
- Work from an issue. Update the docs the change touches, and add a line to *Unreleased* in [CHANGELOG.md](CHANGELOG.md) for anything users or operators notice.
- VoxBar describes itself on its own terms: don't name or compare with other products in code, docs, commits or issues.
- `dev` and `main` require the **CI result** and CodeQL checks. Dependabot updates go to `dev`; patch and minor ones merge by themselves once they pass, major ones wait for review.
- Report security problems privately ([SECURITY.md](SECURITY.md)).

## What CI checks

| Job | Checks |
| --- | --- |
| Lint | Dart and Go formatting, shell scripts, workflows (actionlint), doc links, alert rules (`promtool`) |
| Analyze & Test | `flutter analyze`, every test on Linux (goldens included), app coverage (floor 65%), the shims compile on their own |
| Server | `go vet`, tests with Postgres and `-race`, coverage (floor 75%), `govulncheck`, the image starts against Postgres |
| Build Windows / Linux / macOS | Speech libraries built by the scripts above; every test with the release's own libraries and real models (nothing may skip); the real-time benchmark; the app starts (Windows: stays responsive and closes cleanly; Linux: the AppImage on a virtual display); Windows installer installs and uninstalls |
| Build Android | APKs and App Bundle carry the speech libraries; the release APK runs on an emulator |
| Build iOS | Unsigned app with the shims as frameworks |
| CI result | All of the above passed: the check branch protection requires |
| Publish release | Nightly from `dev`, stable when the Release PR is merged into `main`; checksums, attestations, server image with SBOM ([docs/RELEASING.md](docs/RELEASING.md)) |
| Deploy VoxBar Cloud | Stable releases: Trivy scan, deploy to the WebStack VM, live checks ([docs/OPERATIONS.md](docs/OPERATIONS.md#deploy)) |
