"""Turns meeting corpora into what test/eval/meeting_eval_test.dart reads.

For each meeting, OUT/<id>.wav (16 kHz mono PCM16, the first --minutes) and
OUT/<id>.json: {"id", "language", "segments": [{"start", "end", "speaker",
"text"}]} with the reference transcript of that stretch.

  python -I prepare.py alimeeting Eval_Ali/Eval_Ali_far OUT [--minutes 10]
  python -I prepare.py ami ami/sdm OUT [--minutes 10]

AliMeeting (OpenSLR 119, Mandarin, far field: channel 1 of the 8-mic
array): https://www.openslr.org/119/. AMI single distant microphone test
set (English), as published in argmaxinc/ami-openbench on Hugging Face.
Needs numpy, soundfile and pyarrow.
"""
import argparse
import io
import json
import re
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

RATE = 16000


def write(out: Path, meeting: str, language: str, audio: np.ndarray, rate: int,
          segments: list, minutes: float) -> None:
    if audio.ndim > 1:
        audio = audio[:, 0]
    if rate != RATE:
        # Linear resampling is enough for an evaluation input.
        n = int(len(audio) * RATE / rate)
        audio = np.interp(np.linspace(0, len(audio) - 1, n), np.arange(len(audio)), audio)
    limit = minutes * 60 if minutes > 0 else len(audio) / RATE
    audio = audio[: int(limit * RATE)]
    kept = [s for s in segments if s["end"] <= limit and s["text"].strip()]
    sf.write(out / f"{meeting}.wav", np.clip(audio, -1, 1), RATE, subtype="PCM_16")
    (out / f"{meeting}.json").write_text(json.dumps(
        {"id": meeting, "language": language, "segments": kept}, ensure_ascii=False, indent=1))
    speakers = len({s["speaker"] for s in kept})
    print(f"{meeting}: {len(audio) / RATE / 60:.1f} min, {len(kept)} segments, {speakers} speakers")


def textgrid(path: Path) -> list:
    """Segments of a Praat TextGrid: one interval tier per speaker."""
    segments, speaker, start, end = [], None, None, None
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("name ="):
            speaker = line.split("=", 1)[1].strip().strip('"')
        elif line.startswith("xmin ="):
            start = float(line.split("=", 1)[1])
        elif line.startswith("xmax ="):
            end = float(line.split("=", 1)[1])
        elif line.startswith("text =") and speaker:
            text = line.split("=", 1)[1].strip().strip('"')
            if text:
                segments.append({"start": start, "end": end, "speaker": speaker, "text": text})
    return sorted(segments, key=lambda s: s["start"])


def alimeeting(src: Path, out: Path, minutes: float) -> None:
    for wav in sorted((src / "audio_dir").glob("*.wav")):
        meeting = "_".join(wav.stem.split("_")[:2])  # R8001_M8004_MS801 -> R8001_M8004
        audio, rate = sf.read(wav, dtype="float32")
        write(out, meeting, "zh", audio, rate, textgrid(src / "textgrid_dir" / f"{meeting}.TextGrid"), minutes)


def ami(src: Path, out: Path, minutes: float) -> None:
    import pyarrow.parquet as pq

    for part in sorted(src.glob("test-*.parquet")):
        table = pq.read_table(part)
        for i in range(table.num_rows):
            row = {k: table.column(k)[i].as_py() for k in table.column_names}
            audio, rate = sf.read(io.BytesIO(row["audio"]["bytes"]), dtype="float32")
            meeting = Path(row["audio"].get("path") or f"ami_{part.stem}_{i}").stem
            # Words to segments: a speaker's words until another speaker or a
            # pause of over 1 s.
            segments = []
            for word, speaker, start, end in zip(row["transcript"], row["word_speakers"],
                                                 row["word_timestamps_start"], row["word_timestamps_end"]):
                last = segments[-1] if segments else None
                if last and last["speaker"] == speaker and start - last["end"] <= 1.0:
                    last["text"] += " " + word
                    last["end"] = end
                else:
                    segments.append({"start": start, "end": end, "speaker": speaker, "text": word})
            write(out, meeting, "en", audio, rate, segments, minutes)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("corpus", choices=["alimeeting", "ami"])
    parser.add_argument("src", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--minutes", type=float, default=10)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    {"alimeeting": alimeeting, "ami": ami}[args.corpus](args.src, args.out, args.minutes)


if __name__ == "__main__":
    sys.exit(main())
