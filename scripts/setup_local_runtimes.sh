#!/usr/bin/env bash
# VoxBar Local Runtime Setup Script (Linux & macOS)
# Builds/installs local llama-server and the Python ONNX speech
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

if command -v python3 >/dev/null 2>&1; then
  echo "==> Creating Python ONNX virtual environment at $VENV_DIR..."
  python3 -m venv "$VENV_DIR"
  "$VENV_DIR/bin/pip" install --upgrade pip
  "$VENV_DIR/bin/pip" install numpy sherpa-onnx
else
  echo "WARN: python3 not found; skipping ONNX speech worker venv."
fi

if command -v crispasr-server >/dev/null 2>&1 || [ -x "$BIN_DIR/crispasr-server" ]; then
  echo "==> crispasr-server already available (Cohere Transcribe 2.0 GGUF)."
else
  echo "==> Note: Optional CrispASR runtime not detected."
  echo "    For Cohere Transcribe 2.0 / Nano GGUF (Q5_K), install crispasr-server"
  echo "    (or compile libvoxbar_crispasr via scripts/build_native_runtimes.sh)."
fi

echo "==> Done! Binaries in: $BIN_DIR"
echo "    Add $BIN_DIR to PATH or set paths in VoxBar -> Settings -> Local Inference Runtime."
