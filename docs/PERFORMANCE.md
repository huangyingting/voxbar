# Performance and battery

What uses CPU and battery while VoxBar records, what the app does to keep it low, and how to measure it. The reasoning behind it, and the traps found on the way: [PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md).

## What a recording costs

While recording, VoxBar runs speech detection (Silero VAD), speaker separation (Sortformer or Nemotron 3), speech recognition, and, where needed, echo cancelling and denoising. All of it runs on the device's CPU, on worker isolates, so the UI isolate only forwards audio frames.

Measured with the real-time benchmark (below), as CPU seconds per minute of recording. Setup: SenseVoice Small, one speaker channel with speaker separation, 2 minutes of speech with pauses, on one Linux VM core class (Xeon Platinum 8370C), with the speech libraries a release ships.

| Setting | Before (1.6.0 dev) | Now |
| --- | --- | --- |
| Standard | 19.6 | 13.2 |
| Low power | not measured | 9.2 |

On a phone the CPU work takes longer and draws less power per second; the measurement here is for comparing changes. With the screen on, the display uses more power than all of the speech work.

Where the time goes, in the standard setting:

- **Speaker separation** was more than half of the speech work. The Sortformer models are now INT8 (about 30% less CPU, 174 MB instead of 469 MB, the same speakers in the tests). Low-power mode runs them on one thread with steps of about 20 s instead of 10 s, for about 40% less again; speakers then appear about 10 s later.
- **Voiceprints** (WeSpeaker) cost about 30 ms of CPU per second of audio. One is taken from the middle 3 s of a turn, and only until a speaker has 10 in the recording (a turn whose speaker isn't known yet always gets one): voice recognition and saved voices work the same, without one per turn for the whole meeting.
- **The denoiser** (DPDFNet), which lets speech detection hear through noise, is the most expensive part when it runs: about 100 ms of CPU per second of audio, more than everything else together. It runs only while the place is noisy (or set to noisy), and low-power mode leaves it off unless the place is set to noisy. GTCRN, the smaller model sherpa-onnx also runs, was only 15% cheaper (the cost is per step, not in the network), and an INT8 DPDFNet crashed sherpa-onnx's denoiser.
- **Speech detection** (Silero VAD) costs about 6 ms of CPU per second of audio, and stops during digital silence.
- **Speech recognition**: the final text of each segment, plus a speculative decode at each pause that makes the captions appear sooner. Four in five are taken as the segment's text when the pause holds, so they add about 15–25% recognition work. Low-power mode skips them, and so does the app while it is minimized or in the background.
- Long silences are left out of speaker separation.

## What the app does to save power

- **Low-power mode** (Settings › Recording › Transcription performance) turns off the word-by-word captions, recognizes on one thread, runs speaker separation at the lighter pace, and uses the denoiser only where the user says it is noisy. It also applies by itself while the system saves power (battery saver, or the device running hot), checked once a minute.
- **Quiet threads.** onnxruntime's worker threads sleep between steps instead of spinning, for the app's own models and for sherpa-onnx's recognizer (through a `cpu:<config file>` provider next to the model). On Linux and macOS, the OpenMP threads of Cohere Transcribe wait passively too.
- **Efficiency cores on Apple platforms.** Speech detection, echo cancelling, denoising and speaker separation run at the *utility* quality of service, which macOS and iOS schedule on efficiency cores at lower clocks (`voxbar_efficient_begin` in the shims). Recognition does too in low-power mode.
- **Fewer threads.** Two threads per model on machines with 4 or more cores: more threads mostly add contention.
- **The UI.** While recording, only the meters (4 updates a second, 1 in the background or in low-power mode, in 10% steps) and the clock change; the clock shows in the meters' frame. Each is a `VbTicker`: a fixed size on a layer of its own, so a tick repaints it alone (`test/ui/live_repaint_test.dart`). Before, every tick repainted the whole window: the shell's `LayoutBuilder` lays itself out again whenever anything in it rebuilds, which repaints all it holds. With Impeller a frame still draws the whole window on the GPU, so what remains is the number of frames: about 4 a second while someone speaks, 1 in silence, none when nothing changes. A new transcript turn builds one card, not every visible one; long transcripts show a window of turns, and the full transcript sheet is a lazy list.

## Why not the GPU or the NPU

- **Android**: NNAPI is deprecated, and there is no GPU execution provider for onnxruntime on Android that runs these models well. The NPUs need a model compiled per chip family (Qualcomm QNN, MediaTek NeuroPilot). INT8 models on the CPU's dot-product instructions are what runs well on every phone.
- **iOS and macOS**: the Neural Engine is the efficient place for these models, but it needs them converted to Core ML with fixed input sizes. The onnxruntime Core ML provider would run the INT8 models mostly on the CPU anyway. This is the next step for Apple devices, and needs measuring on a device.
- Short bursts of work (a segment every few seconds) gain less from a GPU than a long batch does: the GPU has to wake up for each one.

## Notes on the speech runtimes

- onnxruntime 1.25 and later (sherpa-onnx 2.x ships 1.28) run dynamically quantized MatMuls with *unsigned* INT8 weights about 2× slower on x86 than 1.24 ([microsoft/onnxruntime#34035](https://github.com/microsoft/onnxruntime/issues/34035)). VoxBar's SenseVoice and Sortformer files are quantized with signed 7-bit weights, per channel (`tools/quantize_int8.py` in the model mirror). On a Xeon with VNNI the SenseVoice model is twice as fast as the unsigned one, on an AVX2 EPYC 18% faster, and its text on the test recordings is closer to the FP32 model's. Quantize new ONNX models the same way: full 8-bit signed weights overflow onnxruntime's AVX2 kernel (x86 without VNNI: AMD before Zen 4, Intel before Ice Lake), and the model outputs garbage. For models quantized upstream that way (Nemotron 3), the sessions ask for onnxruntime's exact kernel on such CPUs (`session.x64quantprecision`).
- The Sortformer step length is a parameter of `voxbar_diar_open` (`chunk_frames`, 0 for the model's own).

## Measuring

**The real-time benchmark** replays speech into the live pipeline in real time with the real models and prints CPU per minute, decode times, text latency and UI-isolate work:

```
VOXBAR_BENCH=1 VOXBAR_BENCH_SECONDS=120 VOXBAR_BENCH_MODEL=sensevoice-small-int8 \
  flutter test test/native/realtime_benchmark_test.dart
```

CI runs it on every desktop build and puts the numbers in the run's summary. Runs vary by about 10%, and GitHub's runners vary more: the same job lands on an AMD EPYC 7763 (Zen 3, no VNNI) or on newer Intel and AMD CPUs with VNNI, which run the INT8 models two to three times as fast. Compare runs on the same CPU (the summary names it). On Windows with a VNNI Xeon the standard setting used 13.0 CPU s per minute and low-power 8.4, as on Linux. On the EPYC 7763 low-power mode's single recognition thread falls behind during continuous speech, and text came up to 8 s late.

**Apple in CI.** The macOS job runs the same benchmark on GitHub's Apple Silicon runner, and every platform's numbers land in the run's summary. That runner is a virtual M1 with 3 cores: Core ML can't build models there, and its Metal device is a paravirtual GPU that runs Cohere Transcribe at a fraction of a Mac's speed (0.84× real time, against SenseVoice's 0.1× on its CPU). So CI measures the CPU path (where the INT8 SenseVoice is 2.7× as fast as FP32: 474 ms against 1,262 ms per 11 s of audio). On first use ggml compiles its Metal shaders (minutes on that VM; cached afterwards). The Neural Engine, a real GPU and iPhones need real hardware: a self-hosted Mac runner, or a device cloud, which needs an Apple Developer account to sign the test build.

**Where native time goes (Linux).** Run the benchmark, then profile its process:

```
sudo perf record -F 499 -g -p "$(pgrep -n flutter_tester)" -- sleep 60
sudo perf report --no-children --sort sym
```

`MlasGemm…` symbols are model math; `SpinPause` is onnxruntime spinning.

**On an Android phone.** `app/tool/battery/android_battery.sh start`, record, then `… report`: the battery drain per hour and VoxBar's estimated share, CPU time and wake locks from `batterystats`. For a true drain, connect adb over Wi-Fi and unplug the cable. Android Studio's Power Profiler shows the same per component.

**On an iPhone or a Mac.** Xcode's Energy Impact gauge while debugging, or Instruments' *Power Profiler* template on a release build. Measure with the screen off and on separately.

**The UI.** After each recording the app logs its frame rate and build and raster times (`[perf] Recording performance` in the log: `uiFps`, `uiBuildMsPerFrame`, `uiRasterMsPerFrame`). `flutter run --profile` with DevTools' Performance view shows frame times and which widgets rebuild; *Highlight repaints* shows what each frame repaints. A debug build is several times slower and says nothing about performance. A Linux VM without a GPU rasterizes in software (llvmpipe), so there the frames themselves show up as CPU.
