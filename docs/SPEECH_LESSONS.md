# Speech lessons

What making VoxBar's on-device speech accurate and fast taught us: how we evaluate, which models we chose and why, how real time works without a streaming model, and what detection, noise, echo, gain and speakers each needed. [SPEECH_PIPELINE.md](SPEECH_PIPELINE.md) describes the pipeline as it is; the numbers behind it are in [app/README.md](../app/README.md#speech-models). CPU and battery have their own page, [PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md).

## 1. Evaluate on audio like the users'

**One benchmark per question.** Choosing a recognizer, a pause length, a denoiser or a gain needs different audio:

| Question | Audio | Test |
| --- | --- | --- |
| Which model, per language | FLEURS validation clips: read speech, close to the microphone | the model evaluation behind the *Speech Models* table |
| Where to cut segments | FLEURS clips joined into long audio | `test/eval/segmentation_accuracy_eval_test.dart` |
| Noise | FLEURS mixed with DEMAND noise (10 places) at 0, 5, 10 and 20 dB | `test/eval/noise_eval_test.dart` |
| Real meetings: far field, overlap, several speakers | AliMeeting (Mandarin) and AMI (English), 10 minutes each | `test/eval/meeting_eval_test.dart` |
| Does it still work, on every platform | short fixtures, some synthesized (code-switched Mandarin and English) | `test/native/` in CI |

**A clean benchmark can rank models wrongly for the real task.** On FLEURS, the large Cohere Transcribe 2.0 was the most accurate model in every language. On meetings recorded across a table it was worse than Nano in English (38.3% WER against 37.0%) and worse than SenseVoice in Chinese (30.7% CER against 25.9%). A planned "transcribe again with the best model after the meeting" would have spent battery to make transcripts worse, and was dropped. Chinese meetings now use SenseVoice everywhere.

**Run the evaluation through the app, not around it.** The meeting evaluation calls the same import path the app uses: decoding, gain, Silero, segmenting, recognition, speaker separation, voiceprints. A model scored on hand-cut segments would have missed that the biggest loss was speech detection skipping quiet far-field speech, a bigger effect than any model change (Chinese CER 43.9% → 26.4%).

**Test each part with and without the change.** Raising quiet speech helped speech detection, did nothing for SenseVoice and helped Cohere Nano, and made speaker separation more confused. Applied everywhere it looked like one number; switched on for one part at a time it showed which parts should get it. The same held for denoising (good for detection, bad for recognition).

**Normalize before scoring, and say how.** CER for Chinese, Japanese and Korean, WER otherwise, after removing punctuation, case and filler words (um, 嗯…). Without it, a model that writes "um" loses to one that doesn't. Speaker error is a diarization error rate at 1 s steps with a greedy one-to-one mapping; overlapping speech beyond one speaker counts as missed, so it can't reach 0. Compare runs scored the same way only.

**Check the evaluation measured what it claims.** The hotword run first showed no change at all: the hotword function was an optional native symbol that the library probe didn't list, so the app never called it. A result of exactly zero difference deserves suspicion. A native test now fails if the shim doesn't take hotwords.

**Long runs need planning.** On a loaded 8-core machine a 10-minute meeting took one to two minutes with SenseVoice, a few with Cohere Nano and ten or more with the large model; the full set is hours. Drop runs whose answer you can already derive, run the cheap model first, and don't trust timing columns from parallel runs (accuracy doesn't depend on load; speed does).

## 2. Choosing models

**Measure every candidate the same way.** More than a dozen candidates went through the same FLEURS set on the same 4-core CPU with 2 threads: error per language, decode time / audio time, peak memory. Most were decided by the table, not by their reputation.

- **Whisper was removed.** It always computes a 30 s window, so a 3 s phrase costs as much as 30 s of audio; it was slower than real time on 4 cores and less accurate than the alternatives in every language (Chinese 9.1% CER against 4.0% for Cohere Nano).
- **Cohere Transcribe 2.0 Nano Q5_K became the default**: 14 languages, 2.7–4.8% on zh/en/ja/de, about 4× faster than real time on 2 threads, 400 MB.
- **SenseVoice Small** is about 8× faster than Nano and the only good Cantonese model; on real Chinese meetings it is also the most accurate.
- **Other quantizations of the same model were worse.** Nano Q8_0 was 5× slower with the same accuracy; INT4 cut Chinese sentences off (54.6% CER).
- **Larger LLM-based recognizers** (Qwen3-ASR, GLM-ASR, FireRedASR2) were slower than Nano without a clear accuracy gain.

**A model the engine can't read may crash the app.** Three catalog models were in an export format the bundled sherpa-onnx couldn't load; two of them terminated the process. The shim now checks a model's files before loading and returns an error for layouts it doesn't support.

**A catalog entry isn't a feature.** The first catalog listed Silero VAD and four diarizers that nothing ever ran: users could download a gigabyte of models that did nothing, while speakers were guessed from loudness. A model goes into the catalog with the code that runs it and a native test of its output, or not at all.

**Port by matching a reference.** Each speaker model was first reproduced in Python, then in C. The native code matches the reference on a 4-speaker clip (Sortformer to 1e-6, Silero exactly); only then were accuracy and speed measured.

## 3. Real time without a streaming model

**Pseudo-streaming beat a second, streaming model.** Captions used to come from decoding the current segment again every 1.4 s: by the code's own arithmetic, each second of speech was decoded 4–5 times. The options were a small streaming model for captions (two passes) or cutting at natural pauses and decoding each segment once. No small streaming model covered our languages: multilingual ones are 300–450 MB, the small ones cover one or two languages, and their captions would differ from the final text. Cutting at pauses needs no extra model, works in every language, and what appears is the final text.

**Decode when the pause begins, not when it is confirmed.** At the start of a pause the speech so far is decoded; if the pause holds, that is the segment's text, and four times in five it does. Text appeared about 300 ms sooner (p95 0.75 s against 1.06 s). The decode is timed to finish as the pause is confirmed, from the speed measured on the device.

**Fit segments to the device.** A segment is at most what decodes in about 2 s at the measured speed (5–8 s), and at the limit it is cut where speech was weakest in its last 1.5 s. The model is timed on a moment of silence right after it loads, so a phone gets its own value from the first sentence instead of a desktop's. When decoding falls behind, segments get longer, so fewer, larger decodes catch up.

**The first text needs a warm model and an early first segment.** Cohere's first text once took 13.6 s on an 11 s utterance: the segment waited for the speaker to stop, captions stayed off until a first decode had measured the speed, and the model loaded only for the first segment (about 4 s). Loading the model when the recording starts, shorter pauses as a segment grows, and letting the first caption be the speed test brought it to 2.6 s.

**How long a pause ends a sentence depends on the language, not the device.** On long Chinese and English audio with both models, 500 ms after 2.5 s of speech matched or beat long segments; 250–400 ms made Chinese worse, because Chinese sentences have long internal pauses. Two smarter ideas failed the same test: the models' punctuation (SenseVoice ends every fragment with a full stop) and a dedicated end-of-turn model (Smart Turn), which raised Chinese CER from 4.6% to 6.6%: it was trained to say when a user has finished talking to an assistant, not where a monologue's sentences end.

## 4. Speech detection

**A learned VAD, and a gate only for digital silence.** Silero replaced an energy threshold: it ignores keyboards, fans and music, and fewer false segments are fewer wasted decodes. A level gate in front of it, to save CPU, cost a third of FLEURS English's words at -60 dBFS: quietly recorded speech is often below that. Only frames under -90 dBFS (exact zeros: a muted mic, nothing playing) skip Silero, and its first 300 ms of each silence still go through so its state settles.

**Far-field speech is quiet, and detection misses it.** AliMeeting's table microphone records speech around -37 dBFS, AMI's around -49 dBFS, 15–30 dB under close speech. Raising each channel's loud end to -18 dBFS (at most +30 dB) took Chinese meeting CER from 43.9% to 26.4%; one meeting went from 92% to 17%. A lower target or maximum did worse in Chinese and no better in English. The gain rises slowly, falls at once, never clips, and holds on steady noise, which it would only make louder.

**Denoise for the detector, not the recognizer.** In noisy places a denoised copy of the microphone (DPDFNet) helps Silero tell speech from noise: at 5 dB SNR, noise taken for speech fell from 2.7 to 0.3 times per clip in English and from 4.4 to 0.9 in Chinese, and error fell with it (Chinese 11.2% → 6.3%). Recognizing the denoised audio itself was worse for SenseVoice, so the recognizer hears the audio as recorded. The smaller DPDFNet cost half the CPU of DPDFNet2 for the same accuracy here. Clean audio was not hurt (Chinese 2.1% → 1.8%).

## 5. Echo

**Detect echo, don't remove it.** On a call through speakers the microphone hears the other side again. Removing the echo with a suppressor took the user's own voice down by about 9 dB when both spoke at once. Comparing loudness envelopes couldn't tell quiet speech over loud echo from echo: tuned never to drop the user's speech, it caught 40% of echoes. What works is an adaptive filter (speexdsp) that learns how the speakers reach the microphone, and keeping only how much of each 100 ms it could explain: a segment that was nearly all explained is echo and isn't transcribed, and the user's voice, absent from the system audio, is never reduced. The microphone audio itself stays as recorded.

**Keep a text check behind the acoustic one.** Before the filter has learned the room, an echoed segment can get through; it is withdrawn once the filter knows better, and a mic turn that repeats a system-audio turn is dropped.

## 6. Speakers

**Choose which audio to separate.** With the microphone and the system audio, the microphone is the user, and only the system audio needs separating: that removes the hardest case, the user and the far end talking over each other. A microphone-only recording is one room and is separated as such.

**Leave long silences out.** The diarizer hears speech with silences over 2 s removed. Separation stayed correct with 4 s pauses between speakers, for less CPU.

**The speaker model wants the audio as recorded.** Raised far-field audio confused it (Chinese meeting speaker error 42.2% → 43.8% with the gain), even where recognition gained. Each part of the pipeline gets the audio that is best for it.

**Voiceprints need little audio.** Three seconds from the middle of a turn describe a voice, ten voiceprints describe a speaker; same-speaker scores were 0.81–0.91 and different speakers at most 0.20.

## 7. Vocabulary

**Hotwords help domain terms without hurting the rest.** Each AMI meeting's domain words (6+ letters, said twice or more, in at most a quarter of the meetings) given to Cohere's decoder as hotwords came out right more often in all eight meetings (82.7% → 86.9%), and WER didn't rise. The boost is 2; upstream measured 3 making the decoder loop.

**Defaults become everyone's input.** The custom vocabulary shipped pre-filled with the app's own product terms. Once the vocabulary fed the recognizer's hotwords, those would have biased every user's transcripts towards words they never say. Check what a default flows into when you give it a new use.

## 8. What didn't work

- **A streaming caption model**: none small enough covers our languages; pause-based segmenting does the job with no extra model.
- **Punctuation or an end-of-turn model to end sentences**: both cut Chinese sentences in the wrong place.
- **A -60 dBFS gate before Silero**: lost a third of quietly recorded English.
- **Denoising before recognition**: worse text with SenseVoice (Cohere in Chinese was an exception, noted for later).
- **Echo suppression, and envelope-based echo detection**: took the user's voice down, or missed most echo.
- **Gain for speaker separation**: more speaker confusion.
- **The large model as a final pass after meetings**: worse than the live models on meetings.
- **Cohere Nano Q8_0 and INT4, Whisper, Qwen3-ASR, GLM-ASR, FireRedASR2**: slower, less accurate, or both.

## Checklist for a speech change

1. Pick the evaluation that matches the question (section 1), and run it through the app's own path.
2. Run it before and after, per language, scored the same way.
3. For a change that touches several parts, test it per part: detection, recognition, speakers.
4. If nothing changed at all, check the change actually ran.
5. Check clean audio isn't hurt, not only the case you're fixing.
6. Write the numbers where the design is described (app/README, *Speech Pipeline Design*), and what didn't work in section 8.
