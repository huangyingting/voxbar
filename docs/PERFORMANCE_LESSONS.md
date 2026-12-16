# Performance lessons

What optimizing VoxBar for battery and speed taught us: how to find where the time goes, the traps we fell into, and what to check before changing anything. [PERFORMANCE.md](PERFORMANCE.md) has the current numbers and the measuring commands; this page is the reasoning behind them, for the next round. Speech accuracy: [SPEECH_LESSONS.md](SPEECH_LESSONS.md); the app's threads and state: [APP_DESIGN_LESSONS.md](APP_DESIGN_LESSONS.md); native code, tests, CI and releases: [ENGINEERING_LESSONS.md](ENGINEERING_LESSONS.md).

The work behind it: recording CPU went from 19.6 to 13.2 CPU seconds per minute in the standard setting and 9.2 in low-power mode, and a recording now repaints its meter and clock instead of the whole window.

## 1. Measure before you optimize

**Guesses were wrong more often than right.** We expected the speech recognizer to dominate. It was less than half: speaker separation was more than half of the model work, a voiceprint per turn roughly a fifth, and in noisy places the denoiser costs more than everything else together. Every change below started from a measurement, and several ideas died at the measurement.

**Measure the real pipeline, in real time.** `test/native/realtime_benchmark_test.dart` replays speech into the live pipeline at the speed it was spoken, with the real models, and reports CPU seconds per minute of recording, decode speed, text latency and UI-isolate work. A model micro-benchmark misses what the pipeline adds: speculative decodes, voiceprints, threads waiting on each other.

**Attribute by switching things off.** The fastest way to learn what a part costs is to run the benchmark without it: no speaker separation (`speakerMode: 'solo'`), one thread, low-power mode, no denoiser. Four two-minute runs showed speaker separation at about 40% of the CPU when a profiler couldn't (call stacks through onnxruntime didn't unwind).

**Then profile the part.** `perf record` on the test process, sorted by symbol: `MlasGemm…` is model math, `SpinPause` is onnxruntime spinning, `[JIT]` in `llvmpipe` threads is software rendering. A 30-line throwaway test that times one model on synthetic input (per second of audio) gives a number in seconds.

**Profile the real app too.** The Linux profile build on a virtual display, with speech played into a virtual microphone, showed what no test did: almost half of the app's CPU while recording was the software GPU drawing frames. The app logs its own numbers after each recording (`[perf] Recording performance`: CPU per minute, frame rate, build and raster time per frame), which made before/after comparisons of real recordings trivial.

## 2. Distrust the setup before the code

Three times a result was wrong because of the setup, not the code.

- **Stale libraries.** The local native libraries were still the previous runtime version (sherpa-onnx 1.12.40), because the build cache was keyed by platform, not by version. Every "before" number was measured against the wrong runtime. The cache folder now includes the versions (`build_native_runtimes.sh`, `.ps1`).
- **A shared machine.** Another project's emulator and Gradle build took 6 cores in the middle of a comparison: CPU numbers jumped 20% with no change. Check `top` before trusting a number, and when the machine is busy, compare things that don't depend on it (frames per second, render objects painted, decode counts).
- **Varying CI hardware.** The same GitHub job lands on an AMD EPYC 7763 without VNNI or on newer CPUs with it, and INT8 models run two to three times as fast on the latter. A "Windows is slow" finding was a different CPU. The benchmark summary now names the CPU; compare runs on the same one.

## 3. Distrust your metrics

**A metric can be wrong in a way that sends you the wrong way.** The performance report said speculative decodes almost doubled recognition work (`decodeMultiplier` 1.86). Counting them directly showed four in five became the final text: about 15–25% extra. The report counted a speculation as wasted as soon as it finished, before the segment took it. It now counts one only when it is replaced or dropped. Before optimizing a number, check the number with a second, independent count.

**A benchmark must fail when it measures nothing.** With the speech libraries missing, the benchmark passed with zero decodes and a beautiful 0.5 CPU seconds per minute. It now requires that a model ran.

## 4. Models and runtimes

**Quantize, then check the output against the full-precision model.** Dynamic INT8 quantization of the MatMul weights (`tools/quantize_int8.py` in the model mirror) cut the speaker model from 469 MB to 174 MB and its CPU by about 30%. "It still works" isn't the check. We fed the same 4 minutes of four voices to both models and compared every 80 ms frame: 99.6–99.8% agreed, with the same error against the truth. For recognition we compared the text of every test recording with the FP32 model's.

**A runtime upgrade can halve your speed.** sherpa-onnx 2.0.4 brought onnxruntime 1.28, which runs MatMuls with *unsigned* INT8 weights about twice as slowly on x86 as 1.24 did ([microsoft/onnxruntime#34035](https://github.com/microsoft/onnxruntime/issues/34035)). The upstream SenseVoice export had unsigned weights, so recognition silently got 2× slower with the upgrade. We bisected it with the Python wheels of each onnxruntime version against the same model, which took minutes. After a runtime upgrade, rerun the benchmark against the old version.

**Signed weights, 7-bit range, per channel.** Re-quantizing with signed weights restored the speed, and the text got closer to the FP32 model's. But full 8-bit signed weights overflow onnxruntime's AVX2 kernel on CPUs without VNNI, and the model then outputs garbage: on CI's AMD runners SenseVoice returned empty text. Locally (a VNNI Xeon) everything passed. Weights in a 7-bit range (`reduce_range`) are correct everywhere and still use the fast kernels: 18% faster than the unsigned model on that AMD CPU, 2× on the Xeon. The exact kernel (`session.x64quantprecision`) also fixes the overflow, but is as slow as the unsigned path even where it isn't needed. The shims ask for it only on x86 without VNNI, for models quantized upstream with full-range weights. Test quantized models on a CPU without VNNI, not just on your own.

**Some models don't get cheaper.** The denoiser runs a small network 100 times a second (every 10 ms of audio). Its cost is per step: onnxruntime's overhead per run and sherpa-onnx's STFT, not the network's arithmetic. GTCRN, a model file 16 times smaller, was only 15% cheaper, and an INT8 DPDFNet crashed the denoiser. When a profile shows the model math as a small share, a smaller model won't help. Running the model less often will.

**Threads that spin burn battery.** onnxruntime's pool threads spin between operators and after each run. For models that run in bursts every few seconds, that spinning is pure waste. Our own sessions set `session.intra_op.allow_spinning=0`. sherpa-onnx's recognizer only takes such settings from a file named in its provider string (`cpu:<file>`), which the shim writes next to the model. Read your library's source for how it passes options through; there was a way, undocumented.

**More threads mostly add contention.** Two threads per model already decode several times faster than real time. One thread used about the same total CPU as two in our benchmark, only later, so the thread count is a latency setting, not a power setting.

**Streaming models have a step size.** Each Sortformer step also re-runs its speaker cache and FIFO, so doubling the step (124 to 248 frames) cut its CPU by about 40% at the same accuracy. The cost is speakers named about 10 s later, a fair trade in low-power mode. It is a parameter of the shim now, not a constant in the model file.

**Take as much input as the answer needs.** A voiceprint costs about 30 ms of CPU per second of audio, and was taken from every turn, all of it. Three seconds describe a voice, and ten voiceprints describe a speaker well, so voiceprints now come from the middle 3 s of a turn, and only until a speaker has 10. Recognition of known people didn't change.

## 5. The pipeline

**Don't do work nobody sees.** Speculative decodes exist to show captions sooner, so they stop while the app is minimized. The meters slow to once a second in the background. Before keeping a cost, ask who benefits from it at that moment.

**Speculation is worth it when it is usually right.** Decoding at the start of each pause made text appear about 300 ms sooner (p95 0.75 s against 1.06 s without), and four in five speculations became the final text, so it costs little. Measure the hit rate before cutting it, or before adding more of it.

**Wake-ups cost on their own.** The iPhone microphone delivered 33 ms buffers (1,600 frames at 48 kHz, under Apple's documented 100–400 ms range), three times the wake-ups of Android's 100 ms. A one-second UI-stall watchdog kept an idle app waking in the background on Android, where the process and its timers keep running. Count periodic timers and callbacks, not just CPU.

**Schedule for efficiency, not speed, where speed isn't needed.** On Apple platforms, work that only has to keep up with a recording (speech detection, echo cancelling, speaker separation) runs at the *utility* quality of service, which the system places on efficiency cores. Threads created during that call, such as onnxruntime's pool, inherit the class. Android has no equivalent an app can rely on.

## 6. UI rendering

**Rebuilds can look fine while repaints are terrible.** Only the meter's widget rebuilt on each tick, which looked ideal in DevTools' rebuild counts. Yet each tick repainted 440–580 render objects, the whole window. Rebuild counts and repaint counts are different questions; check both.

**`LayoutBuilder` near the top of the tree is a trap.** In current Flutter, a `LayoutBuilder` runs its layout again whenever anything inside it rebuilds, and that layout repaints everything it holds. VoxBar's shell wrapped the whole window in one to read the width, so a meter changing 5 times a second repainted the window 5 times a second. Reading `MediaQuery.sizeOf(context)` gives the same width without it. Where a `LayoutBuilder` must stay, put a `RepaintBoundary` directly under it.

**Things that tick need a fixed size and a layer of their own.** A widget whose size changes when its value changes (bars growing, digits changing) lays out its parents, and the layout repaints them. `VbTicker` gives the meter and the clock a fixed size (measured from their widest content) and a `RepaintBoundary`: a tick now repaints 0–17 render objects instead of hundreds. Tight constraints make a render object its own relayout boundary; that, more than the `RepaintBoundary`, is what keeps a change local.

**With Impeller, the frame count is what matters.** Impeller redraws the whole frame on the GPU each time, however little changed, so repaint boundaries save CPU on the UI thread but not GPU work. What saves GPU energy is fewer frames: meters in 10% steps (a finer change was invisible but still cost a frame), 4 updates a second instead of 5, the clock shown in the meters' frame instead of its own, and 1 update a second in low-power mode. Recording went from 5.1 to 3.7 frames a second while someone speaks, 1 in silence.

**Find the cause with the framework's own tools.** These found every repaint problem in minutes, in a plain widget test:

- `debugProfilePaintsEnabled` with `debugOnProfilePaint`: counts what each frame paints. A frame with no change should paint 0.
- `debugPrintMarkNeedsLayoutStacks`: who asked for a layout, and through which ancestor it spread.
- `debugPrintMarkNeedsPaintStacks` and `debugOnRebuildDirtyWidget`: who asked for a repaint, and what rebuilt.

**Turn the finding into a test.** `test/ui/live_repaint_test.dart` fails if a meter or clock tick repaints more than a handful of render objects, at desktop and phone sizes. Rendering regressions are silent otherwise.

**A machine without a GPU shows rendering as CPU.** On a Linux VM (Mesa's llvmpipe) each frame cost about 27 ms of CPU. That made frames easy to see in a profile, but don't take those milliseconds as a phone's.

## 7. Apple, Windows and CI

**What a CI runner can tell you about Apple.** GitHub's macOS runner is a virtual M1 with 3 cores and no Neural Engine. Core ML can't build models there, and its Metal device is paravirtual: Cohere Transcribe on it runs below real time. It measures the CPU path well (INT8 SenseVoice 2.7× as fast as FP32 on Apple Silicon), so the benchmark runs there and its numbers sit next to Linux's and Windows'. The Neural Engine, a real GPU and iPhones need real hardware.

**GitHub's macOS queue.** Jobs waiting for a macOS runner were cancelled after 15 minutes, and only one seemed to run at a time: `macos-15` and `macos-latest` jobs stalled while `macos-26` ones started. The iOS and macOS jobs now run one after the other on `macos-26`.

**Probe on a throwaway branch.** Questions about CI hardware (does Core ML work on the runner? is Windows slower on the same CPU? which quantization overflows on AMD?) were answered by a workflow on a temporary branch: install onnxruntime, download a model or a build artifact, time the variants, delete the branch. Each took 10–20 minutes and settled what local guessing couldn't.

**Windows looked slower and wasn't.** On the same CPU class, Windows matched Linux. The first Windows probe ran on an older AMD CPU, where low-power mode's single recognition thread falls behind during continuous speech.

## 8. What didn't work, and why

Knowing what was tried saves the next person the time.

- **INT8 denoiser**: crashed sherpa-onnx's denoiser. **GTCRN**: 15% cheaper, because the cost is per step.
- **Deferring speaker separation to after the meeting**: moves the energy, doesn't save it, unless the device is charging then.
- **Longer speaker steps in the standard setting**: 1 CPU second a minute for speakers named 10 s later; kept for low-power mode only.
- **Core ML on CI**: the runner can't build models.
- **Android GPU or NPU**: no general onnxruntime GPU provider that runs these models well, NNAPI deprecated, NPUs need a build per chip family.

## Checklist for a performance change

1. Run the real-time benchmark before and after, on the same machine, with nothing else running, and the libraries the release ships.
2. Switch the part off to learn its share before optimizing it.
3. Check the metric you're improving with an independent count.
4. For a new or re-quantized model: compare its output with the full-precision model on real audio, and run it on an x86 CPU without VNNI.
5. After a runtime upgrade: rerun the benchmark against the old version.
6. For UI that updates while recording: count repaints per tick (`debugOnProfilePaint`), and keep `live_repaint_test.dart` passing.
7. Count wake-ups (timers, callbacks, frames) as well as CPU.
8. Write down what didn't work in section 8.
