#!/usr/bin/env bash
# Downloads the speech models the real-speech tests use (Light: SenseVoice
# Small, Balanced: Cohere Transcribe 2.0 Nano; DPDFNet for noisy places)
# into DIR, skipping files already there, and checks their SHA-256.
#
# Usage: scripts/fetch_test_models.sh DIR
# Then run the tests with
#   VOXBAR_COHERE_MODEL_PATH=DIR/cohere-transcribe-2-nano-q5_k.gguf
#   VOXBAR_SENSEVOICE_MODEL_DIR=DIR/sensevoice-small-int8
#   VOXBAR_DENOISER_MODEL_PATH=DIR/dpdfnet_baseline.onnx
set -euo pipefail

DIR="${1:?usage: $0 DIR}"
mkdir -p "$DIR/sensevoice-small-int8"

sha() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

get() { # url file sha256
  if [[ -s "$2" && "$(sha "$2")" == "$3" ]]; then return; fi
  echo "Downloading $(basename "$2")"
  curl -fsSL --retry 3 -o "$2.part" "$1"
  [[ "$(sha "$2.part")" == "$3" ]] || { echo "Checksum mismatch: $1"; exit 1; }
  mv "$2.part" "$2"
}

# VoxBar's mirror on Hugging Face, at the commit the app downloads from.
HF=https://huggingface.co/huangyingting/voxbar-models/resolve/31c84aeb247ec76e3ffc7afbefdef7c859967bbf
get "$HF/cohere-transcribe-2-nano/cohere-transcribe-2-nano-q5_k.gguf" \
  "$DIR/cohere-transcribe-2-nano-q5_k.gguf" \
  3382370e11f8bc6bf69e98873af20fc8fdb04f30bdc57521640f740405f5acbe
SV="$HF/sensevoice-small-int8"
get "$SV/model.int8.onnx" "$DIR/sensevoice-small-int8/sensevoice-small.int8.onnx" \
  c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51
get "$SV/tokens.txt" "$DIR/sensevoice-small-int8/tokens.txt" \
  f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc
get "$HF/dpdfnet/baseline.onnx" \
  "$DIR/dpdfnet_baseline.onnx" \
  371d26182aff0e1e0d31354e24c81f79cd57458f5a7dd003fc10a7ebf64255e0
ls -l "$DIR" "$DIR/sensevoice-small-int8"
