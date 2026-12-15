#!/usr/bin/env bash
# Installs the speech models the native tests use (test/native) into DIR,
# laid out as the app installs them (a one-file model as its file, a
# multi-file model as a folder named after its id), from VoxBar's mirror at
# the commit the app downloads from. Files already there are kept; every
# file's SHA-256 is checked (test/data/test_models_test.dart keeps these in
# step with the app's catalog).
#
# Usage: scripts/fetch_test_models.sh DIR
# Then:  VOXBAR_MODELS_DIR=DIR flutter test test/native
set -euo pipefail

DIR="${1:?usage: $0 DIR}"
HF=https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8

sha() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# get <file in the mirror> <path under DIR> <sha256>
get() {
  local dest="$DIR/$2"
  if [[ -s "$dest" && "$(sha "$dest")" == "$3" ]]; then return; fi
  mkdir -p "$(dirname "$dest")"
  echo "Downloading $2"
  curl -fsSL --retry 3 -o "$dest.part" "$HF/$1"
  [[ "$(sha "$dest.part")" == "$3" ]] || { echo "Checksum mismatch: $1"; exit 1; }
  mv "$dest.part" "$dest"
}

# Light preset: SenseVoice Small.
get sensevoice-small-int8/model.s8.int8.onnx sensevoice-small-int8/sensevoice-small.s8.int8.onnx \
  184282d558eafaf63bfee6918c4b5f63847893735d81a691da3c95084cb8ac2b
get sensevoice-small-int8/tokens.txt sensevoice-small-int8/tokens.txt \
  f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc
# Balanced preset: Cohere Transcribe 2.0 Nano.
get cohere-transcribe-2-nano/cohere-transcribe-2-nano-q5_k.gguf cohere-transcribe-2-nano-q5_k.gguf \
  3382370e11f8bc6bf69e98873af20fc8fdb04f30bdc57521640f740405f5acbe
# Noisy places.
get dpdfnet/baseline.onnx dpdfnet_baseline.onnx \
  371d26182aff0e1e0d31354e24c81f79cd57458f5a7dd003fc10a7ebf64255e0
# Speakers: voice identity and the three diarizers.
get wespeaker-voxceleb-resnet34-LM/voxceleb_resnet34_LM.onnx voxceleb_resnet34_LM.onnx \
  7bb2f06e9df17cdf1ef14ee8a15ab08ed28e8d0ef5054ee135741560df2ec068
get sortformer-4spk/diar_streaming_sortformer_4spk-v2.1.int8.onnx diar_streaming_sortformer_4spk-v2.1.int8.onnx \
  8002b0387464c7b170c274367dcc9a1bad711502270a361d4855979b780b3eb9
get ultra-sortformer-8spk/diar_streaming_sortformer_8spk-v1.int8.onnx diar_streaming_sortformer_8spk-v1.int8.onnx \
  c9ec79e1def170b8a3e2a13def55f35fb870f6c0515a300418c4a90754f1ab8a
get nemotron3-diarization/step_int8.onnx nemotron3-diarization/step_int8.onnx \
  1f18a5aed4909677d3618c9e6ed6e3003720b6d6e766f0f8b337aa4fcb0a9d2a
get nemotron3-diarization/embed.onnx nemotron3-diarization/embed.onnx \
  2e8796e42286abe2e2d7d44a97fab7e5a7d06b2d4cbee82a3a0f730cfff84a33
get nemotron3-diarization/mel_filters.bin nemotron3-diarization/mel_filters.bin \
  bce5ec5f194a5913f6508cee5a85512e7bad2352db8fc28f5c6ff75af8b09137
get nemotron3-diarization/silence_embeds.bin nemotron3-diarization/silence_embeds.bin \
  d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7

find "$DIR" -type f | sort
