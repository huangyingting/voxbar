# Multilingual Speech Test Fixtures

Normalized 16 kHz, mono, 16-bit signed PCM (`pcm_s16le`) WAV audio fixtures used to verify VoxBar's WAV decoder, VAD pipeline, and local multilingual transcription (Cohere Transcribe via CrispASR, SenseVoice via sherpa-onnx) across 8 languages, plus Mandarin–English code-switching.

## Fixtures

| File | Language | Duration | Size | Source | Reference Transcription |
| --- | --- | ---: | ---: | --- | --- |
| `en_jfk.wav` | English (`en`) | 11.00 s | 344 KB | `ggml-org/whisper.cpp` (`samples/jfk.wav`, public domain speech) | `And so my fellow Americans, ask not what your country can do for you, ask what you can do for your country.` |
| `en.wav` | English (`en`) | 7.15 s | 224 KB | `csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17` (`test_wavs/en.wav`) | `The tribal chieftain called for the boy and presented him with 50 pieces of gold.` |
| `zh.wav` | Mandarin Chinese (`zh` / `zh-CN`) | 5.59 s | 175 KB | `csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17` (`test_wavs/zh.wav`) | `开放时间早上9点至下午5点。` |
| `yue.wav` | Cantonese (`yue` / `zh`) | 5.15 s | 161 KB | `csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17` (`test_wavs/yue.wav`) | `這幾個字都表達不到我想說的意思` |
| `ja.wav` | Japanese (`ja`) | 7.20 s | 226 KB | `csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17` (`test_wavs/ja.wav`) | `うちの中学は弁当性で持っていない場合は50円の学校販売のパンを買う。` |
| `ko.wav` | Korean (`ko`) | 4.61 s | 145 KB | `csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17` (`test_wavs/ko.wav`) | `조금만 생각을 하면서 살면 훨씬 편할 거야` |
| `es.wav` | Spanish (`es`) | 2.45 s | 77 KB | `csukuangfj/sherpa-onnx-nemo-fast-conformer-ctc-be-de-en-es-fr-hr-it-pl-ru-uk-20k` (`test_wavs/es.wav`) | `Más vale, pájaro en mano que cien volando...` |
| `fr.wav` | French (`fr`) | 3.58 s | 112 KB | `csukuangfj/sherpa-onnx-nemo-fast-conformer-ctc-be-de-en-es-fr-hr-it-pl-ru-uk-20k` (`test_wavs/fr.wav`) | `Les Ombrons d'hier ne gagnent pas les matchs d'aujourd'hui.` |
| `de.wav` | German (`de`) | 2.75 s | 87 KB | `csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8` (`test_wavs/de.wav`) | `Alles hat ein Ende, nur die Wurst hat zwei.` |
| `zh_en_codeswitch.wav` | Mandarin with English (`zh` + `en`) | 7.33 s | 229 KB | Synthesized with Azure AI Speech (`zh-CN-XiaoxiaoMultilingualNeural`) for VoxBar | `我们下周五之前要把 pricing proposal 发给客户，这个 deadline 很重要，记得 follow up 一下。` |
| `en_stereo44k.m4a` | English | 7.15 s | 58 KB | `en.wav`, AAC 64 kbps, 44.1 kHz stereo (ffmpeg) | Same as `en.wav` (import decoding: downmix and resample) |
| `zh.mp3` | Mandarin | 5.59 s | 33 KB | `zh.wav`, MP3 48 kbps, 22.05 kHz (ffmpeg) | Same as `zh.wav` |
| `en_jfk.mp4` | English | 11.00 s | 72 KB | `en_jfk.wav` with a black 64x64 H.264 video, AAC 48 kbps, 48 kHz (ffmpeg) | Same as `en_jfk.wav` (a meeting app's video recording) |
| `noise_cafeteria.wav` | (noise) | 10.00 s | 313 KB | DEMAND (`PCAFETER`, ch01, from 60 s; CC BY 4.0, Thiemann, Ito & Vincent 2013), at -30 dBFS | None: café babble for the noisy-place tests |

## Running the Local ASR Integration Test

1. Build the native shims into `build/native/` (`scripts/build_native_runtimes.sh linux`, or set `VOXBAR_NATIVE_LIB_DIR`): `libvoxbar_crispasr.so` with `libcrispasr.so` beside it, and `libvoxbar_sherpa.so` with `libsherpa-onnx-c-api.so` / `libonnxruntime.so`.
2. Put the models in `~/.local/share/voxbar/models/` (or set the env overrides):
   - `cohere-transcribe-2-nano-q5_k.gguf` (`VOXBAR_COHERE_MODEL_PATH`)
   - `sensevoice-small-int8/` with `sensevoice-small.int8.onnx` and `tokens.txt` (`VOXBAR_SENSEVOICE_MODEL_DIR`)
3. Run:

```bash
flutter test test/local_asr_integration_test.dart
```

When a native library or model is absent (for example in standard CI jobs), the WAV fixture integrity test still runs while the engine groups are skipped cleanly.
