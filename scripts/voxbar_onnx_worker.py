#!/usr/bin/env python3
"""VoxBar Local ONNX Speech Worker (TalkBar 0.3.7 parity).

Binds strictly to loopback (default 127.0.0.1:8084) and serves:
  GET  /health      - Runtime capabilities and the loaded ASR model
  POST /transcribe  - sherpa-onnx ASR (SenseVoice Small, GigaAM v3)

Dependencies:
  - Python 3.9+ stdlib only for server boot and health
  - `pip install numpy sherpa-onnx` for speech recognition
"""

from __future__ import annotations

import argparse
import io
import json
import os
import struct
import sys
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

try:
    import numpy as np
except ImportError:
    np = None  # type: ignore

try:
    import sherpa_onnx
except ImportError:
    sherpa_onnx = None  # type: ignore


def read_wav_mono_f32(wav_bytes: bytes) -> tuple[list[float], int]:
    """Decodes 16-bit PCM WAV bytes to mono float32 samples in [-1, 1]."""
    with wave.open(io.BytesIO(wav_bytes), "rb") as wf:
        channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        nframes = wf.getnframes()
        raw = wf.readframes(nframes)

    if sampwidth != 2:
        raise ValueError(f"Expected 16-bit PCM WAV, got {sampwidth * 8}-bit")

    total_samples = len(raw) // 2
    ints = struct.unpack(f"<{total_samples}h", raw)
    if channels == 1:
        samples = [s / 32768.0 for s in ints]
    else:
        samples = []
        for i in range(0, total_samples, channels):
            acc = sum(ints[i : i + channels]) / channels
            samples.append(acc / 32768.0)

    if framerate != 16000 and len(samples) > 1:
        ratio = 16000.0 / float(framerate)
        out_len = max(1, int(len(samples) * ratio))
        resampled = []
        for i in range(out_len):
            src = i / ratio
            idx = int(src)
            frac = src - idx
            s0 = samples[min(idx, len(samples) - 1)]
            s1 = samples[min(idx + 1, len(samples) - 1)]
            resampled.append(s0 * (1.0 - frac) + s1 * frac)
        return resampled, 16000

    return samples, framerate


SENSEVOICE_LANGUAGES = frozenset({"zh", "en", "ja", "ko", "yue"})


class OnnxSpeechRuntime:
    def __init__(
        self,
        models_dir: str,
        asr_model: str = "",
        asr_id: str = "",
        asr_language: str = "auto",
    ) -> None:
        self.models_dir = models_dir
        self.asr_model = asr_model
        self.asr_id = asr_id
        self.asr_language = asr_language

        self._asr_recognizer: Any = None
        self._asr_kind: str = ""
        self._asr_error: str = ""

        if sherpa_onnx is not None and self.asr_model:
            self._asr_recognizer = self._try_init_sherpa_asr(
                self.asr_model, language=self.asr_language
            )

    def _try_init_sherpa_asr(self, model_path: str, language: str = "auto") -> Any:
        """Loads a SenseVoice or GigaAM (NeMo CTC) sherpa-onnx export."""
        if sherpa_onnx is None:
            return None
        self._asr_error = ""
        p = Path(model_path)
        search_dir = p if p.is_dir() else p.parent
        onnx_files = (
            [p] if p.is_file() and p.suffix == ".onnx" else list(search_dir.rglob("*.onnx"))
        )
        tokens_files = list(search_dir.rglob("tokens.txt"))
        if not onnx_files or not tokens_files:
            return None
        tokens = str(tokens_files[0])

        names = [f.name.lower() for f in onnx_files]
        if len(onnx_files) != 1 or any(
            n.startswith(("encoder", "decoder", "joiner")) or "-model." in n
            for n in names
        ):
            # sherpa-onnx would abort the whole process on an unknown layout.
            self._asr_error = (
                "Unsupported speech model: the ONNX worker runs SenseVoice and "
                "GigaAM (NeMo CTC) sherpa-onnx exports only."
            )
            print(f"[voxbar_onnx_worker] {self._asr_error}", file=sys.stderr)
            return None
        model = str(onnx_files[0])
        num_threads = max(1, (os.cpu_count() or 2) // 2)
        lang = (language or "auto").split("-")[0].lower()

        try:
            if "sense" in model.lower() or "sense" in str(search_dir).lower():
                self._asr_kind = "sense-voice"
                return sherpa_onnx.OfflineRecognizer.from_sense_voice(
                    model=model,
                    tokens=tokens,
                    language=lang if lang in SENSEVOICE_LANGUAGES else "auto",
                    use_itn=True,
                    num_threads=num_threads,
                )
            self._asr_kind = "nemo-ctc"
            return sherpa_onnx.OfflineRecognizer.from_nemo_ctc(
                model=model,
                tokens=tokens,
                num_threads=num_threads,
            )
        except Exception as exc:
            self._asr_error = str(exc)
            print(f"[voxbar_onnx_worker] ASR init warning: {exc}", file=sys.stderr)
            return None

    def health(self) -> dict[str, Any]:
        return {
            "status": "ok",
            "models_dir": self.models_dir,
            "packages": {
                "numpy": np is not None,
                "sherpa_onnx": sherpa_onnx is not None,
            },
            "loaded": {"asr": self._asr_recognizer is not None},
            "asr_kind": self._asr_kind,
            "asr_error": self._asr_error,
            "configured": {
                "asr_id": self.asr_id,
                "asr_model": self.asr_model,
            },
        }

    def run_transcribe(
        self, wav_bytes: bytes, language: str = "auto", model_id: str = ""
    ) -> dict[str, Any]:
        samples, sr = read_wav_mono_f32(wav_bytes)
        if not samples:
            return {"text": "", "language": language, "engine": "empty", "confidence": 0.0}

        if self._asr_recognizer is not None and np is not None:
            stream = self._asr_recognizer.create_stream()
            stream.accept_waveform(sr, np.array(samples, dtype=np.float32))
            self._asr_recognizer.decode_stream(stream)
            text = (stream.result.text or "").strip()
            return {
                "text": text,
                "language": language,
                "engine": f"onnx-asr:{model_id or self.asr_id}",
                "asr_kind": self._asr_kind,
                "confidence": 0.92,
            }

        return {
            "text": "",
            "language": language,
            "engine": f"onnx-asr-unavailable:{model_id or self.asr_id}",
            "asr_kind": self._asr_kind,
            "confidence": 0.0,
            "error": self._asr_error
            or (
                "sherpa-onnx/onnxruntime ASR recognizer not loaded. "
                "Install `pip install onnxruntime numpy sherpa-onnx` and download an ONNX ASR model."
            ),
        }


def make_handler(runtime: OnnxSpeechRuntime) -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            sys.stderr.write(f"[voxbar_onnx_worker] {fmt % args}\n")

        def _send_json(self, code: int, payload: dict[str, Any]) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            if self.path.split("?")[0] == "/health":
                self._send_json(200, runtime.health())
                return
            self._send_json(404, {"error": "Not found"})

        def do_POST(self) -> None:
            route = self.path.split("?")[0]
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b""
            language = self.headers.get("X-VoxBar-Language", "auto")
            model_id = self.headers.get("X-VoxBar-Model-Id", "")

            try:
                if route in ("/transcribe", "/inference"):
                    res = runtime.run_transcribe(
                        raw, language=language, model_id=model_id
                    )
                    status = 200 if not res.get("error") else 503
                    self._send_json(status, res)
                    return
                self._send_json(404, {"error": f"Unknown route: {route}"})
            except Exception as exc:
                self._send_json(500, {"error": str(exc)})

    return Handler


def main() -> int:
    parser = argparse.ArgumentParser(description="VoxBar Local ONNX Speech Worker")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8084)
    parser.add_argument("--models-dir", default="")
    parser.add_argument("--asr-model", default="")
    parser.add_argument("--asr-id", default="")
    args = parser.parse_args()

    if args.host not in ("127.0.0.1", "localhost", "::1"):
        print(
            f"[voxbar_onnx_worker] Refusing non-loopback bind host: {args.host}",
            file=sys.stderr,
        )
        return 2

    runtime = OnnxSpeechRuntime(
        models_dir=args.models_dir,
        asr_model=args.asr_model,
        asr_id=args.asr_id,
    )
    server = ThreadingHTTPServer((args.host, args.port), make_handler(runtime))
    print(
        f"[voxbar_onnx_worker] Listening on http://{args.host}:{args.port}",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
