# The speech pipeline

How a recording becomes a transcript on the device: what runs, in which order, on which thread, with which model. Nothing here needs a network; AI notes and other cloud features start from the finished transcript. Why each part is built the way it is, and what it was measured on, is in [app/README.md](../app/README.md#speech-pipeline-design) and [SPEECH_LESSONS.md](SPEECH_LESSONS.md); what it costs in CPU and battery is in [PERFORMANCE.md](PERFORMANCE.md).

```mermaid
flowchart LR
  subgraph Platform
    MIC[Microphone] --> CAP[Capture]
    SYS[System audio] --> CAP
    CAP --> WAV[(Recording, as captured)]
  end
  CAP -- 100 ms frames --> UI[UI isolate]
  UI -- frames --> PIPE
  subgraph PIPE[Audio pipeline isolate, per channel]
    ECHO[Echo detector] 
    NOISE[Noisy-place detector, denoiser]
    GAIN[Quiet speech raised]
    VAD[Silero VAD, segmenter]
  end
  PIPE -- pause onsets, segments --> LIVE[Live transcription]
  PIPE -- audio while someone speaks --> SPK
  LIVE --> ASR[ASR worker: SenseVoice or Cohere Transcribe]
  ASR --> TEXT[Text: language check, glossary]
  SPK[Speaker worker: Sortformer or Nemotron 3, WeSpeaker] -- who spoke when --> TURNS
  TEXT --> TURNS[Turns] --> DB[(SQLite)]
```

## 1. Capture

Each platform records the microphone and, where it can, what the device plays, as two separate channels. Frames of 100 ms reach the Dart side, and the recording is written to a WAV file as it was captured: no gain, no denoising, no echo removal.

| Platform | Microphone | System audio |
| --- | --- | --- |
| Windows | WASAPI | WASAPI loopback |
| macOS | AVAudioEngine | ScreenCaptureKit (needs the *Screen & System Audio Recording* permission) |
| Linux | PulseAudio / PipeWire (`parec`, `pw-record`) | the default output's monitor |
| Android | `AudioRecord` (as tuned for speech recognition), in a foreground service | MediaProjection playback capture |
| iOS | AVAudioEngine | ReplayKit broadcast extension |

On phones, *Use the phone's voice processing* (Settings › Recording › *Transcript accuracy*, off by default) records through the system's call processing instead: Android's `VOICE_COMMUNICATION` source with its echo canceller, noise suppressor and gain control, iOS's voice processing on the input node.

## 2. The audio pipeline isolate

`AudioPipeline` (`lib/services/audio_pipeline.dart`) is a long-lived isolate. The UI isolate hands it every frame (as `TransferableTypedData`); it sends back only what changed: pause onsets, finished segments, speaker audio, levels, the noisy-place state. Each channel has its own state. For each frame, in order:

1. **Echo detector** (mic and system both recorded). An adaptive filter (speexdsp) learns how the speakers reach the microphone and keeps, for each 100 ms, how much of the mic it could explain. A mic segment that was nearly all explained is the call's echo: it is marked and not transcribed. A segment let through before the filter learned the echo is withdrawn once it has. The audio itself isn't changed.
2. **Noisy-place detector** (mic). A place is noisy when the quietest tenth of the last 15 s stays above -55 dBFS (quiet again under -60 dBFS), and for the first 3 s of every recording. There, Silero hears the microphone denoised by DPDFNet; nothing else does. *Quiet room* and low-power mode keep it off, *Noisy place (café, open office)* keeps it on.
3. **Quiet speech raised** (`SpeechGain`, on by default). The loud end of the last 10 s (its 90th percentile) is brought to -18 dBFS, at most +30 dB, rising 0.5 dB per frame and falling at once, never clipping, holding on steady noise. Silero and the recognizer hear the raised audio; speaker separation, the echo and noise detectors and the recording don't.
4. **Silero VAD and the segmenter** (`ChannelVadBuffer`). Silero judges each 32 ms window; frames of digital silence (under -90 dBFS: nothing playing, a muted mic) skip it once it has settled. A segment ends at a pause: 700 ms while it is short, 500 ms once it has 2.5 s of speech, so text keeps coming during a monologue. A segment is at most what decodes in about 2 s on this device (5–8 s, from the speed measured when the model loaded); a segment at the limit is cut where speech was weakest in its last 1.5 s, not mid-word. When the pause begins, the pipeline reports a *pause onset*, timed so a decode started then finishes as the pause is confirmed.
5. **Speaker audio**. The channel that is diarized gets its 16 kHz audio while someone speaks; silences over 2 s are left out, so the diarizer hears the conversation as continuous.

## 3. Recognition

`LiveTranscriptionService` (`lib/services/live_transcription_service.dart`) turns segments into text; the model runs on the ASR worker isolate (`NativeEngineWorker('asr')`), one job at a time, finished segments before speculative ones.

- **The model.** SenseVoice Small INT8 (sherpa-onnx) when the first transcription language is Chinese or Cantonese, Cohere Transcribe 2.0 Nano Q5_K (CrispASR) otherwise; Cohere Transcribe 2.0 Q5_K on powerful desktops by choice, GigaAM v3 for Russian (*Speech Models* in app/README). The model loads when the recording starts and decodes a moment of silence to measure its speed on this device, which sets the segment limit and the decode timing from the first sentence.
- **Speculative decoding.** At a pause onset the speech so far is decoded at once. If the pause holds, that decode is the segment's text (about four times in five); if speech goes on, it is shown as a caption. Speculative decodes run only while captions are visible and the device decodes at least twice as fast as real time, and are refused rather than queued when the worker is busy. Low-power mode turns them off.
- **Catching up.** When decoding falls behind, segments get longer (fewer, larger decodes) until it catches up; finished segments are never dropped.
- **Languages.** One transcription language is passed to the model as is. With several (the default is the system's language plus English), the model detects the language; a result in a script none of them uses (a short segment misheard as Japanese) is decoded again in the first language.
- **Hotwords** (Cohere only; *Favour known words and names*, on by default). Up to 60: the glossary's spellings, the custom vocabulary, the meeting's attendees and the people saved by voice, as contextual biasing in Cohere's decoder (boost 2). Set once per recording.
- **Text.** Empty results are dropped; the custom vocabulary's spellings and the glossary's replacements are applied.

## 4. Speakers

`SpeakerTracker` (`lib/services/speaker_pipeline.dart`) decides who spoke; the models run on the speaker worker isolate (`NativeEngineWorker('speaker')`).

- **Which channel.** With the microphone and the system audio, the microphone is "You" and only the system audio is separated. A microphone-only recording is separated as one room. *Just me* turns separation off.
- **Separation.** Streaming Sortformer (4 speakers) or Nemotron 3 (up to 8; ~4× faster), INT8. *Automatic* picks Sortformer for up to 4 and Nemotron 3 for more. Turns appear at once under a provisional speaker and move to their speaker when the diarizer has processed their audio: about 10 s later with Sortformer, 30 s with Nemotron 3. Low-power mode steps Sortformer at 248 frames instead of 124, for speakers named about 10 s later still.
- **Voiceprints.** WeSpeaker ResNet34 embeddings from the middle 3 s of a turn, up to 10 per speaker per recording. A new diarizer voice is matched against the session's earlier speakers and the saved voices (including "You", learned from the microphone) before a new "Speaker N" is made; a speaker the user names is saved and recognized in later recordings.

## 5. Turns and storage

A segment's text and its speaker become a `TranscriptTurn`. The same voice going on after a short pause is joined into the previous turn. A mic turn that repeats a system-audio turn (a call through speakers, missed by the echo detector) is dropped. Turns are written to SQLite as they arrive, and the session row's speakers and talk time are updated; the full-text index is rebuilt once, when the recording stops.

## 6. Importing a recording

A WAV or audio file goes the same way, at once instead of in real time (`importWavBytes`). It is decoded and segmented on a background isolate (`_segmentWav`): quiet speech raised, Silero, and longer segments (a 700 ms pause, halved after 4 s of speech, 250 ms after 8 s; at most 14 s), since no one is waiting for captions. Segments are then decoded in order, and the whole file goes through speaker separation and voiceprints. A recording made before a speech model was ready is transcribed this way once one is (`transcribeWaitingRecordings`).

## 7. Threads

| Thread | Does | Never does |
| --- | --- | --- |
| UI isolate | Layout, painting, state; receives capture frames and forwards them | FFI calls, DSP, model work |
| Audio pipeline isolate | Echo and noise detectors, denoiser, gain, Silero, segmenting | Recognition, speakers |
| ASR worker isolate | Speech recognition, hotwords | Anything else; speculative work when busy |
| Speaker worker isolate | Diarization, voiceprints | Recognition |
| Background isolates | Importing, model downloads (SHA-256 while downloading) | — |

The shims keep loaded models in a cache under one lock, so calls into the same shim run one after another. OpenMP threads wait passively, onnxruntime's threads don't spin between runs, and on Apple platforms the pipeline runs at the *utility* quality of service, on efficiency cores ([PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md)).

## 8. Settings that change it

| Setting | Effect |
| --- | --- |
| Low-power mode | No speculative decodes or captions, one recognition thread, Sortformer at a lighter pace, no denoiser, meters once a second |
| *Where you record* (quiet room, meeting room or call, noisy place, far from the speaker) | Silero's threshold and the pause; the denoiser off or on |
| Speakers (*Just me*, up to 4, more than 4) and the speaker model | Which diarizer runs, or none |
| Transcription languages | The model's language, the retry language, SenseVoice for Chinese |
| Transcript accuracy: quiet speech, hotwords, phone voice processing | Sections 1–3 |
| *Keep recorded audio locally* | Whether the recording is saved as a WAV file at all (needed for playback and re-transcribing) |

The app window minimized: no speculative decodes, meters once a second.

## 9. How it is tested and measured

| What | Where |
| --- | --- |
| Each part against real speech libraries and models | `test/native/` (CI, every platform) |
| CPU per minute, decode speed and text latency in real time | `test/native/realtime_benchmark_test.dart` |
| Real meetings: CER/WER, speaker error, domain terms | `test/eval/meeting_eval_test.dart` ([app/README](../app/README.md#accuracy-in-meetings)) |
| Noise: FLEURS mixed with DEMAND noise at 0–20 dB | `test/eval/noise_eval_test.dart` |
| Segmenting: pause lengths and segment limits on long audio | `test/eval/segmentation_accuracy_eval_test.dart` |
| What a tick of the meters repaints | `test/ui/live_repaint_test.dart` |

## Code map

| Part | File |
| --- | --- |
| Capture | `lib/services/audio_capture_service.dart`, `lib/services/linux_audio_capture.dart`; `android/…/CaptureEngine.kt`, `ios/Runner/AppDelegate.swift`, `macos/Runner/AudioCapture.swift`, `windows/runner/wasapi_audio_capture.cpp` |
| Pipeline isolate, echo and noise detectors | `lib/services/audio_pipeline.dart`, `lib/services/echo_canceller.dart` (`NoisyPlaceDetector`, `MicDenoiser`) |
| Gain | `lib/services/speech_gain.dart` |
| Silero and segmenting, recognition, import | `lib/services/live_transcription_service.dart` |
| Speakers | `lib/services/speaker_pipeline.dart` |
| Worker isolates and FFI | `lib/services/native_engine_worker.dart`, `lib/services/native_ffi_engine_service.dart` |
| Native shims | `native/voxbar_ffi_shim.c` (built twice: `voxbar_crispasr` for Cohere Transcribe, `voxbar_sherpa` for SenseVoice and GigaAM), `native/voxbar_speech.c` (Silero, Sortformer, Nemotron 3, WeSpeaker), `native/voxbar_aec.c` (echo), `native/voxbar_denoise.c` (DPDFNet) |
| Live turns | `lib/state/controllers/recording_controller.dart` |
| Languages and the Chinese model rule | `lib/services/transcription_languages.dart` |
