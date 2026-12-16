# Engineering lessons

What building VoxBar's native code, tests, CI and releases taught us: the problems that cost the most time, why they happened, and what we do now. Performance has its own page, [PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md); [RELEASING.md](RELEASING.md) and [OPERATIONS.md](OPERATIONS.md) say how things are done. This page says why.

## 1. Native code on five platforms

VoxBar runs its speech models through C shims (`app/native/`) over sherpa-onnx, onnxruntime and CrispASR, on Windows, macOS, Linux, Android and iOS. Most of the hard bugs were in the space between those libraries and the operating systems.

**Windows loads the DLL it finds first, not yours.** Windows looks for a DLL's imports next to the program, then in System32, not next to the DLL that imports them. Windows 11 ships its own, older `onnxruntime.dll` in System32, so sherpa-onnx bound to it and crashed. The fix is to load the runtimes that sit beside the shim first, by full path (`preloadShimDependencies` in `native_engine_worker.dart`): Windows then reuses the loaded DLL of that name. Any app shipping onnxruntime on Windows is exposed to this, and it only shows on machines that have the system copy.

**Two thread pools in one process can livelock.** CrispASR's prebuilt libraries compute the mel spectrogram with OpenBLAS, whose thread pool shares the process with ggml's OpenMP threads. In a 90-minute recording every OpenBLAS worker spun in `sched_yield` and transcription never returned. Short tests never showed it. The shim now sets OpenBLAS to the calling thread (`voxbar_single_threaded_blas`): the matrix is small. When two libraries each bring a thread pool, make one of them single-threaded, and test with long inputs.

**Spinning threads fight each other under load.** OpenMP threads spin while waiting by default. With other apps busy (a video call, say), spinning threads wait on each other and burn CPU: with passive waiting (`OMP_WAIT_POLICY=PASSIVE`, set before the library loads), Cohere Transcribe used about 70% less CPU under load, with the text no later. onnxruntime's pools spin too; see PERFORMANCE_LESSONS.md.

**A library's options may only exist in its source.** sherpa-onnx's C API has no field for onnxruntime session options. Its source reads them from a file named in the provider string (`cpu:<file>`, with `SessionConfig.` keys), so the shim writes that file next to the model. Read the source of the version you ship before deciding an option isn't available. Also note what it does when the option is wrong: sherpa-onnx exits the process when the file is missing.

**Some libraries exit the process on bad input.** sherpa-onnx terminates on a model layout it can't read. The shim checks the model's files first (`voxbar_sherpa_discover`) and returns an error for unsupported layouts. Treat a native library's error paths as possibly fatal, and validate inputs before calling it.

**A native crash needs its own record.** When native code crashes, Dart's error handling never runs. `voxbar_crash.c` installs signal handlers (an unhandled-exception filter on Windows) that write the signal, the address, what each part of the app was doing (`voxbar_crash_note`) and the stack, with async-signal-safe calls, then let the crash continue so the OS reporter still runs. The app reads the record on the next launch. Writing "what was running" before each native call turned unreproducible crash reports into actionable ones.

**Paths are UTF-8 in Dart, not on Windows.** C's `fopen` on Windows takes the ANSI code page, so a user folder with Chinese characters breaks it. The shims convert to UTF-16 and use the wide APIs (`_wfopen`, `MultiByteToWideChar`) wherever they open files.

**A dependency can drop a platform between major versions.** sherpa-onnx 2.x publishes no iOS archive. Building it from source took longer than the CI job's 60 minutes. The fix was its official `SherpaOnnxC.framework` from its iOS package (dynamic, onnxruntime private), plus onnxruntime's static framework linked into the shim for VAD, speakers and denoising. Check every platform's artifacts before taking a major version.

**Native calls belong on worker isolates.** An FFI call blocks the isolate that makes it. Every model call runs on a long-lived worker isolate (`NativeEngineWorker`, one per engine family), so the UI never freezes. Jobs are prioritized: model release first, then final segments, then speculative work. Speculative work is refused rather than queued when the worker is busy.

**Know what serializes.** The shims keep loaded models in a process-wide cache under one lock, so two calls into the same shim from different isolates run one after the other. Speech recognition and voiceprints share it. That is fine for short calls; a long one delays the other. Keep per-call work short, or give independent models their own handles.

**Cache builds by the versions they contain.** The native build cache was keyed by platform only. After a runtime upgrade, local builds silently kept the old libraries, and comparisons measured the wrong thing. The cache folder now includes the runtime versions.

## 2. Speech models: hosting and updating

**Download from a mirror you control, at a pinned commit, with checksums.** Models come from VoxBar's own Hugging Face mirror (`huangyingting/voxbar-models`) at a commit pinned in the catalog, and every file's SHA-256 is checked. Upstream repositories move, rename and delete files; a pinned mirror keeps old app versions working. `scripts/fetch_test_models.sh` uses the same commit and checksums, and a test keeps it in step with the catalog.

**A changed model needs a new file name, and cleanup of the old one.** The app decides "installed" by whether the file exists. Changing a file's bytes under the same name leaves existing installs on the old one. Changing the name downloads the new one, but leaves the old file taking hundreds of megabytes, or, inside a model folder, possibly loaded instead. `AppCatalogs.supersededModelFiles` lists replaced files, deleted once their replacement is downloaded.

**Modified models need their own notices.** Upstream licenses apply to quantized files too. The mirror's README and NOTICE say which files VoxBar quantized and how (`tools/quantize_int8.py`), and the app's third-party notices say so per model. A test keeps the in-app notices and THIRD_PARTY_NOTICES.md in step.

**Measure on the audio users have, not only on a benchmark.** On FLEURS (read speech, close to the microphone) the large Cohere Transcribe 2.0 was the most accurate model in every language. On real meetings recorded across a table it was worse than Nano in English and worse than SenseVoice in Chinese, so a planned "transcribe again with the best model after the meeting" would have spent battery to make transcripts worse; it was dropped before shipping. The same meetings showed the biggest loss was elsewhere: far-field speech is 15–30 dB quieter, and speech detection skipped it. Raising it took Chinese CER from 43.9% to 26.4%, more than any model change. `test/eval/meeting_eval_test.dart` runs AliMeeting and AMI meetings through the app's own import path; each part of the pipeline (detection, recognition, speakers) was tested with and without the change, because a change that helps one part can hurt another. Raising the speech helped detection, did nothing or helped recognition, and confused speaker separation.

## 3. Tests

**Tests must not touch the developer's real data.** On Linux, `path_provider` in a test returns the real app-support folder. A test that didn't pass its own folder ran the model catalog's cleanup on the developer's actual models and deleted them. Every test run now gets temporary app folders (`test/flutter_test_config.dart`, `test/support/app_folders.dart`), and `app_folders_test.dart` checks it. If code reaches the file system through a plugin, make the test setup redirect the plugin, not each test.

**Real-time tests can't share the CPU.** Tests that replay speech in real time measure timing: the echo detector's alignment, text latency. Run in parallel, they slowed each other, and a Windows echo test let an echo through at 36 s. Native tests run one file at a time (`--concurrency 1`).

**Windows keeps files open a moment longer.** Right after a recording stops, its file may still be open, and deleting the test's temporary folder fails ("being used by another process"). Tests delete their folders with `deleteTempDir` (`test/support/temp_dir.dart`), which tries again for up to 2 s. Windows also reads text with CRLF line endings, which broke a check that compared lines of `pubspec.yaml` until the lines were trimmed.

**Real I/O inside a widget test needs `runAsync`.** `testWidgets` runs in a fake-async zone. A database opened or a file written directly in the test body waits forever. Do real I/O in `setUp`, or inside `tester.runAsync`.

**Network tests see more than one failure mode.** A test sending an oversized body to the local MCP server sometimes got the 413 response, and sometimes the connection closed mid-upload (`SocketException`, `HttpException`), depending on timing. It accepts all of them: each means "refused".

**Wait for the outcome, not for a fixed time.** A live speaker test on macOS stopped listening before the last turns arrived on a slower runner. It now waits for the six turns, up to 2 minutes. Fixed sleeps encode one machine's speed.

**Test with real models in CI, and let nothing skip there.** Native tests skip locally when a library or model is missing, but CI sets `VOXBAR_REQUIRE_NATIVE=1`, so a missing piece fails the run. The test models are cached by the hash of the fetch script, so changing a model refreshes the cache. A test that silently skips in CI is worse than no test, because it looks like coverage.

**A benchmark must fail when it measured nothing.** The real-time benchmark passed with the speech libraries missing (no decodes, almost no CPU). It now requires that a model ran.

**Goldens run on one platform.** Golden images differ by font rendering across operating systems; they run on Linux only (tag `golden`), with a small tolerance for anti-aliasing.

## 4. CI

**Know the runner's limits before you depend on it.** GitHub's macOS runner is a virtual M1 without a Neural Engine or a real GPU (PERFORMANCE_LESSONS.md). Its runner images and labels change: jobs on `macos-15` and `macos-latest` waited for a runner until GitHub cancelled them after 15 minutes, while `macos-26` started. The iOS and macOS jobs now name the image and run one after the other.

**Some downloads fail now and then; retry them yourself.** Gradle downloads the Android NDK in one try, and twice in a day it failed reading the zip. CI now installs the NDK Flutter asks for with `sdkmanager`, with retries, and builds the speech libraries with the same one. The first push of a new container image to GHCR can be refused while the package is being created; the push retries.

**Don't run the same commit twice.** A pull request from `dev` to `main` triggered CI for both the push to `dev` and the pull request, and the second run's macOS job was cancelled for lack of a runner. Pull requests trigger CI only into `dev`; `dev` and `hotfix/**` pushes test what goes to `main`, and those runs supply the Release PR's checks.

**Protect the branch before turning on auto-merge.** Dependabot's auto-merge merged a pull request before branch protection existed, so nothing required CI to pass first. Turn on required checks before anything that merges by itself.

**Answer hardware questions with a probe.** Does Core ML work on the runner? Is Windows slower on the same CPU? Which quantization overflows on AMD? A workflow on a temporary branch answered each in 10–20 minutes: install a runtime, download a model or a build artifact, time the variants, delete the branch. Local reasoning got all three wrong.

**Put the numbers where people look.** Each benchmark writes a row to the run's summary (platform, CPU, CPU per minute of recording, decode speed, latency), so a performance change shows on every platform without opening logs.

**Flaky is a bug.** Every intermittent failure in this project had a cause: file locks, shared CPU, download hiccups, runner queues. Re-running hides it until it happens on release day. Fix the cause, and if it's outside your control, retry the specific step with a limit.

## 5. Releases and secrets

**Version from the history, not from commits a bot makes.** The version comes from Conventional Commits since the last tag (`next_version.sh`: `feat` is minor, `!` or `BREAKING CHANGE` is major, the rest patch; a `release:` label overrides). It lives in the tag only, with no version-bump commits. A rolling Release PR from `dev` to `main` shows the coming version and its notes; merging it releases. Nightlies are one pre-release updated in place, so testers aren't notified for every commit.

**Pre-releases must sort before their release.** The app compares versions to offer updates. `1.6.0-dev.12` has to count as older than `1.6.0`, or nightly testers are never offered the release (`UpdateService.isNewer`).

**Secrets switch features on; their absence must not break the build.** Signing, notarization and store uploads run only when their secrets exist, and everything else builds without them, so the pipeline works for forks and before accounts exist. Signing keys live outside the repository (`~/.voxbar-signing/`, `key.properties` ignored by git). Values are never printed, including in CI logs and debugging output.

**Deploy by image, verify by asking the service.** VoxBar Cloud deploys a released image after a vulnerability scan, then checks the live site: `/healthz` must report the new version, `/readyz` and `/v1/status` answer, and `/metrics` stays closed. Rolling back is deploying an earlier image. A deploy that doesn't check the result is a hope, not a deploy.

## Checklist

- New native dependency: check every platform's artifacts, its thread pools, what it does on bad input, and how it takes options.
- Windows: load your DLLs by full path, use the wide file APIs, expect files to stay open a moment.
- New or changed model: a new file name, its checksum, the superseded entry, the notices.
- Change to speech detection, recognition or speakers: the meeting evaluation before and after, per language, for each part it touches.
- New test: temporary folders, no fixed sleeps, real I/O outside fake async, nothing that skips in CI.
- New CI step that downloads: retries with a limit.
- Flaky run: find the cause before re-running.
