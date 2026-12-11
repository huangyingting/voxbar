#!/usr/bin/env bash
# VoxBar Local Runtime Setup Script (Linux & macOS)
# Builds/installs local llama-server, whisper-server, and the Python ONNX speech
# environment for full offline TalkBar 0.3.7 parity.
set -euo pipefail

DEST_ROOT="${1:-$HOME/.local/share/voxbar/runtimes}"
BIN_DIR="$DEST_ROOT/bin"
SRC_DIR="$DEST_ROOT/src"
VENV_DIR="$DEST_ROOT/onnx_venv"
mkdir -p "$BIN_DIR" "$SRC_DIR"

echo "==> Installing VoxBar local runtimes into $DEST_ROOT"

if ! command -v llama-server >/dev/null 2>&1 && [ ! -x "$BIN_DIR/llama-server" ]; then
  echo "==> Building llama-server from ggml-org/llama.cpp..."
  if [ ! -d "$SRC_DIR/llama.cpp" ]; then
    git clone --depth 1 https://github.com/ggml-org/llama.cpp.git "$SRC_DIR/llama.cpp"
  fi
  cmake -S "$SRC_DIR/llama.cpp" -B "$SRC_DIR/llama.cpp/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "$SRC_DIR/llama.cpp/build" --target llama-server -j "$(nproc 2>/dev/null || sysctl -n hw.ncpu || echo 4)"
  cp "$SRC_DIR/llama.cpp/build/bin/llama-server" "$BIN_DIR/llama-server"
else
  echo "==> llama-server already available."
fi

if ! command -v whisper-server >/dev/null 2>&1 && [ ! -x "$BIN_DIR/whisper-server" ]; then
  echo "==> Building whisper-server & whisper-cli from ggml-org/whisper.cpp..."
  if [ ! -d "$SRC_DIR/whisper.cpp" ]; then
    git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "$SRC_DIR/whisper.cpp"
  fi
  cmake -S "$SRC_DIR/whisper.cpp" -B "$SRC_DIR/whisper.cpp/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "$SRC_DIR/whisper.cpp/build" --target whisper-server whisper-cli -j "$(nproc 2>/dev/null || sysctl -n hw.ncpu || echo 4)"
  cp "$SRC_DIR/whisper.cpp/build/bin/whisper-server" "$BIN_DIR/whisper-server"
  cp "$SRC_DIR/whisper.cpp/build/bin/whisper-cli" "$BIN_DIR/whisper-cli"
else
  echo "==> whisper-server already available."
fi

if command -v python3 >/dev/null 2>&1; then
  echo "==> Creating Python ONNX virtual environment at $VENV_DIR..."
  python3 -m venv "$VENV_DIR"
  "$VENV_DIR/bin/pip" install --upgrade pip
  # sherpa-onnx >= 1.12.35 is required for OfflineRecognizer.from_cohere_transcribe
  "$VENV_DIR/bin/pip" install numpy onnxruntime "sherpa-onnx>=1.12.35"
else
  echo "WARN: python3 not found; skipping ONNX speech worker venv."
fi

if command -v crispasr-server >/dev/null 2>&1 || [ -x "$BIN_DIR/crispasr-server" ]; then
  echo "==> crispasr-server already available (Cohere Transcribe 2.0 Nano GGUF)."
else
  echo "==> Note: Optional CrispASR runtime not detected."
  echo "    For Cohere Transcribe 2.0 Nano GGUF (Q4_K/Q5_K/Q8_0), install crispasr-server"
  echo "    (or compile libvoxbar_ai with -DVOXBAR_WITH_CRISPASR via scripts/build_mobile_runtimes.sh)."
fi

echo "==> Done! Binaries in: $BIN_DIR"
echo "    Add $BIN_DIR to PATH or set paths in VoxBar -> Settings -> Local Inference Runtime."
