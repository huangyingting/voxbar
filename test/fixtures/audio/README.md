# Multilingual Speech Test Fixtures

Normalized 16 kHz, mono, 16-bit signed PCM (`pcm_s16le`) WAV audio fixtures used to verify VoxBar's WAV decoder, VAD pipeline, and local multilingual Whisper (`whisper.cpp`) transcription across 8 languages.

## Fixtures

| File | Language | Duration | Size | Source | Reference Transcription (`ggml-small.bin`) |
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

## Running the Multilingual Whisper Integration Test

1. Ensure the native FFI library is compiled in `build/native/` (`libvoxbar_whisper.so` on Linux, `libvoxbar_whisper.dylib` on macOS, `voxbar_whisper.dll` on Windows), or set `VOXBAR_NATIVE_LIB_DIR`.
2. Ensure `ggml-small.bin` is downloaded to `~/.local/share/voxbar/models/ggml-small.bin` (or set `VOXBAR_WHISPER_MODEL_PATH`).
3. Run:

```bash
flutter test test/whisper_multilingual_test.dart
```

When the local model or native library is absent (for example in standard CI jobs), WAV fixture integrity tests still run while live Whisper FFI inference tests are skipped cleanly.
