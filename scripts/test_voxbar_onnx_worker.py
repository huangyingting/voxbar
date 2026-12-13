#!/usr/bin/env python3
"""Unit tests for scripts/voxbar_onnx_worker.py (stdlib unittest only)."""

from __future__ import annotations

import io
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
    def test_health_works_without_optional_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rt = worker.OnnxSpeechRuntime(models_dir=tmp)
            health = rt.health()
            self.assertEqual(health["status"], "ok")
            self.assertEqual(health["loaded"], {"asr": False})

    def _fake_sherpa(self, calls: list[tuple[str, dict[str, object]]]) -> object:
        class _FakeStream:
            def __init__(self) -> None:
                self.result = types.SimpleNamespace(text=" hello ")

            def accept_waveform(self, _sr: int, _samples: object) -> None:
                return None

        class _FakeRecognizer:
            def create_stream(self) -> _FakeStream:
                return _FakeStream()

            def decode_stream(self, _stream: _FakeStream) -> None:
                return None

        class _FakeOfflineRecognizer:
            @staticmethod
            def from_sense_voice(**kwargs: object) -> _FakeRecognizer:
                calls.append(("sense_voice", kwargs))
                return _FakeRecognizer()

            @staticmethod
            def from_nemo_ctc(**kwargs: object) -> _FakeRecognizer:
                calls.append(("nemo_ctc", kwargs))
                return _FakeRecognizer()

        return types.SimpleNamespace(OfflineRecognizer=_FakeOfflineRecognizer)

    def _model_dir(self, tmp: str, name: str, files: list[str]) -> Path:
        model_dir = Path(tmp) / name
        model_dir.mkdir()
        for f in files:
            (model_dir / f).write_bytes(b"stub")
        (model_dir / "tokens.txt").write_text("<unk> 0\n", encoding="utf-8")
        return model_dir

    def test_loads_sensevoice_with_supported_language_or_auto(self) -> None:
        fake_np = types.SimpleNamespace(
            float32="float32", array=lambda vals, dtype=None: list(vals)
        )
        for language, expected in (("zh-CN", "zh"), ("yue", "yue"), ("de", "auto")):
            calls: list[tuple[str, dict[str, object]]] = []
            with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
                worker, "sherpa_onnx", self._fake_sherpa(calls)
            ), mock.patch.object(worker, "np", fake_np):
                model_dir = self._model_dir(
                    tmp, "sensevoice-small-int8", ["sensevoice-small.int8.onnx"]
                )
                rt = worker.OnnxSpeechRuntime(
                    models_dir=tmp, asr_model=str(model_dir), asr_language=language
                )
                self.assertEqual(rt._asr_kind, "sense-voice")
                self.assertEqual(calls[0][0], "sense_voice")
                self.assertEqual(calls[0][1]["language"], expected)
                wav = _make_pcm16_wav([1000] * 1600, sample_rate=16000)
                self.assertEqual(rt.run_transcribe(wav)["text"], "hello")

    def test_loads_gigaam_as_nemo_ctc(self) -> None:
        calls: list[tuple[str, dict[str, object]]] = []
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
            worker, "sherpa_onnx", self._fake_sherpa(calls)
        ):
            model_dir = self._model_dir(tmp, "gigaamV3", ["model.int8.onnx"])
            rt = worker.OnnxSpeechRuntime(models_dir=tmp, asr_model=str(model_dir))
            self.assertEqual(rt._asr_kind, "nemo-ctc")
            self.assertEqual([c[0] for c in calls], ["nemo_ctc"])

    def test_rejects_unsupported_model_layouts(self) -> None:
        for files in (
            ["encoder.int8.onnx", "decoder.int8.onnx", "joiner.int8.onnx"],
            ["encoder-model.onnx", "decoder_joint-model.onnx", "nemo128.onnx"],
        ):
            calls: list[tuple[str, dict[str, object]]] = []
            with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
                worker, "sherpa_onnx", self._fake_sherpa(calls)
            ):
                model_dir = self._model_dir(tmp, "parakeet", files)
                rt = worker.OnnxSpeechRuntime(models_dir=tmp, asr_model=str(model_dir))
                self.assertEqual(calls, [])
                self.assertIn("Unsupported speech model", rt.health()["asr_error"])


if __name__ == "__main__":
    unittest.main()
