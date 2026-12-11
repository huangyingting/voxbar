#!/usr/bin/env python3
"""Unit tests for scripts/voxbar_onnx_worker.py (stdlib unittest only)."""

from __future__ import annotations

import io
import math
import struct
import sys
import tempfile
import types
import unittest
import wave
from pathlib import Path
from unittest import mock

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import voxbar_onnx_worker as worker  # noqa: E402


def _make_pcm16_wav(
    samples: list[int],
    *,
    sample_rate: int = 16000,
    channels: int = 1,
    sampwidth: int = 2,
) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(channels)
        wf.setsampwidth(sampwidth)
        wf.setframerate(sample_rate)
        if sampwidth == 2:
            wf.writeframes(struct.pack(f"<{len(samples)}h", *samples))
        else:
            wf.writeframes(bytes(samples))
    return buf.getvalue()


class NormalizeCohereLanguageTests(unittest.TestCase):
    def test_supports_all_14_cohere_languages(self) -> None:
        expected = {
            "en",
            "zh",
            "ja",
            "ko",
            "de",
            "fr",
            "es",
            "it",
            "pt",
            "nl",
            "pl",
            "el",
            "ar",
            "vi",
        }
        self.assertEqual(worker.COHERE_SUPPORTED_LANGUAGES, expected)
        for code in expected:
            self.assertEqual(worker.normalize_cohere_language(code), code)
            self.assertEqual(worker.normalize_cohere_language(code.upper()), code)

    def test_strips_regional_subtags_and_normalizes_auto(self) -> None:
        self.assertEqual(worker.normalize_cohere_language("zh-CN"), "zh")
        self.assertEqual(worker.normalize_cohere_language("zh_TW"), "zh")
        self.assertEqual(worker.normalize_cohere_language("pt-BR"), "pt")
        self.assertEqual(worker.normalize_cohere_language("en_US"), "en")
        self.assertEqual(worker.normalize_cohere_language("auto"), "")
        self.assertEqual(worker.normalize_cohere_language("  "), "")
        self.assertEqual(worker.normalize_cohere_language("ru"), "")
        self.assertEqual(worker.normalize_cohere_language("sv-SE"), "")


class WavDecodingTests(unittest.TestCase):
    def test_decodes_mono_16khz_wav(self) -> None:
        wav = _make_pcm16_wav([0, 16384, -16384, 32767], sample_rate=16000)
        samples, sr = worker.read_wav_mono_f32(wav)
        self.assertEqual(sr, 16000)
        self.assertEqual(len(samples), 4)
        self.assertAlmostEqual(samples[1], 0.5, places=3)
        self.assertAlmostEqual(samples[2], -0.5, places=3)

    def test_downmixes_stereo_and_resamples_to_16khz(self) -> None:
        # 48kHz stereo: 300 frames -> 100 mono frames at 16kHz
        stereo = [16384, -16384] * 300
        wav = _make_pcm16_wav(stereo, sample_rate=48000, channels=2)
        samples, sr = worker.read_wav_mono_f32(wav)
        self.assertEqual(sr, 16000)
        self.assertEqual(len(samples), 100)
        self.assertTrue(all(abs(s) < 1e-6 for s in samples))

    def test_rejects_non_16bit_wav(self) -> None:
        wav = _make_pcm16_wav([128, 128, 128], sample_rate=16000, sampwidth=1)
        with self.assertRaises(ValueError):
            worker.read_wav_mono_f32(wav)


class OnnxSpeechRuntimeTests(unittest.TestCase):
    def test_detects_cohere_bundle_without_misclassifying_canary_or_transducer(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rt = worker.OnnxSpeechRuntime(
                models_dir=tmp, asr_id="cohere-transcribe-2-nano-int4-onnx"
            )
            self.assertTrue(
                rt._is_cohere_transcribe_bundle(
                    str(root), root, "encoder.onnx", "decoder.onnx", None
                )
            )

            # External .onnx.data sidecar identifies Cohere even with generic asr_id
            sidecar_dir = root / "bundle"
            sidecar_dir.mkdir()
            (sidecar_dir / "encoder.onnx.data").write_bytes(b"stub")
            generic_rt = worker.OnnxSpeechRuntime(models_dir=tmp, asr_id="custom-asr")
            self.assertTrue(
                generic_rt._is_cohere_transcribe_bundle(
                    str(sidecar_dir), sidecar_dir, "encoder.onnx", "decoder.onnx", None
                )
            )

            # Canary with encoder+decoder (no joiner) should NOT be treated as Cohere
            canary_dir = root / "canary-180m"
            canary_dir.mkdir()
            canary_rt = worker.OnnxSpeechRuntime(models_dir=tmp, asr_id="canary-180m")
            self.assertFalse(
                canary_rt._is_cohere_transcribe_bundle(
                    str(canary_dir), canary_dir, "encoder.onnx", "decoder.onnx", None
                )
            )

            # Transducer with joiner should NOT be treated as Cohere
            self.assertFalse(
                generic_rt._is_cohere_transcribe_bundle(
                    str(sidecar_dir),
                    sidecar_dir,
                    "encoder.onnx",
                    "decoder.onnx",
                    "joiner.onnx",
                )
            )

    def test_health_and_energy_vad_and_diarization_work_without_optional_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rt = worker.OnnxSpeechRuntime(models_dir=tmp, diarizer_id="wespeaker")
            health = rt.health()
            self.assertEqual(health["status"], "ok")
            self.assertIn("packages", health)
            self.assertIn("loaded", health)

            # 0.5s silence + 0.5s 440Hz tone + 0.5s silence at 16kHz
            silence = [0] * 8000
            tone = [int(12000 * math.sin(2 * math.pi * 440 * i / 16000)) for i in range(8000)]
            wav = _make_pcm16_wav(silence + tone + silence, sample_rate=16000)

            vad = rt.run_vad(wav, threshold=0.5)
            self.assertEqual(vad["engine"], "energy-vad-fallback")
            self.assertGreaterEqual(len(vad["segments"]), 1)
            seg = vad["segments"][0]
            self.assertGreaterEqual(seg["start_ms"], 400)
            self.assertLessEqual(seg["end_ms"], 1100)

            diar1 = rt.run_diarize(wav, max_speakers=2)
            diar2 = rt.run_diarize(wav, max_speakers=2)
            self.assertEqual(diar1["speaker_label"], "Speaker 1")
            self.assertEqual(diar2["speaker_label"], "Speaker 1")

    def test_cohere_sherpa_factory_and_dynamic_language_reload(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            model_dir = Path(tmp) / "cohere-transcribe-2-nano-int4-onnx"
            model_dir.mkdir()
            (model_dir / "encoder.onnx").write_bytes(b"enc")
            (model_dir / "decoder.onnx").write_bytes(b"dec")
            (model_dir / "tokens.txt").write_text("<unk> 0\n", encoding="utf-8")

            calls: list[dict[str, object]] = []

            class _FakeStream:
                def __init__(self, text: str) -> None:
                    self.result = types.SimpleNamespace(text=text)

                def accept_waveform(self, _sr: int, _samples: object) -> None:
                    return None

            class _FakeRecognizer:
                def __init__(self, lang: str) -> None:
                    self.lang = lang

                def create_stream(self) -> _FakeStream:
                    return _FakeStream(f"decoded-{self.lang or 'auto'}")

                def decode_stream(self, _stream: _FakeStream) -> None:
                    return None

            class _FakeOfflineRecognizer:
                @staticmethod
                def from_cohere_transcribe(**kwargs: object) -> _FakeRecognizer:
                    calls.append(kwargs)
                    return _FakeRecognizer(str(kwargs.get("language", "")))

            fake_sherpa = types.SimpleNamespace(OfflineRecognizer=_FakeOfflineRecognizer)
            fake_np = types.SimpleNamespace(
                float32="float32",
                array=lambda vals, dtype=None: list(vals),
            )

            with mock.patch.object(worker, "sherpa_onnx", fake_sherpa), mock.patch.object(
                worker, "np", fake_np
            ):
                rt = worker.OnnxSpeechRuntime(
                    models_dir=tmp,
                    asr_model=str(model_dir),
                    asr_id="cohere-transcribe-2-nano-int4-onnx",
                    asr_language="en-US",
                )
                self.assertEqual(rt._asr_kind, "cohere-transcribe")
                self.assertEqual(len(calls), 1)
                self.assertEqual(calls[0]["language"], "en")

                wav = _make_pcm16_wav([1000] * 1600, sample_rate=16000)
                res_en = rt.run_transcribe(wav, language="en-GB")
                self.assertEqual(res_en["text"], "decoded-en")
                # Same normalized language -> no reload
                self.assertEqual(len(calls), 1)

                res_zh = rt.run_transcribe(wav, language="zh-CN")
                self.assertEqual(res_zh["text"], "decoded-zh")
                self.assertEqual(len(calls), 2)
                self.assertEqual(calls[1]["language"], "zh")


if __name__ == "__main__":
    unittest.main()
