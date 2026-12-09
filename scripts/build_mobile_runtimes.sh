#!/usr/bin/env bash
# Builds the ABI-stable libvoxbar_ai shared library for Android (arm64-v8a),
# iOS (arm64), Linux (x64), or Windows (x64) linking whisper.cpp, CrispASR
# (for Cohere Transcribe 2.0 Nano GGUF), sherpa-onnx, and llama.cpp for 100%
# offline in-process mobile AI execution.
#
# Optional environment variables to enable specific native backends:
#   CRISPASR_DIR=/path/to/CrispASR         (adds -DVOXBAR_WITH_CRISPASR -I$CRISPASR_DIR/include -L$CRISPASR_DIR/build -lcrispasr)
#   SHERPA_ONNX_DIR=/path/to/sherpa-onnx   (adds -DVOXBAR_WITH_SHERPA_ONNX)
#   SHERPA_COHERE=1                        (adds -DVOXBAR_WITH_SHERPA_COHERE for sherpa-onnx >= 1.12.39)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:-android}"
OUT_ANDROID="$ROOT_DIR/android/app/src/main/jniLibs/arm64-v8a"
OUT_LINUX="$ROOT_DIR/build/native"

EXTRA_CFLAGS=()
EXTRA_LDFLAGS=()

if [[ -n "${CRISPASR_DIR:-}" ]]; then
  EXTRA_CFLAGS+=("-DVOXBAR_WITH_CRISPASR" "-I${CRISPASR_DIR}/include")
  EXTRA_LDFLAGS+=("-L${CRISPASR_DIR}/build" "-lcrispasr")
fi

if [[ -n "${SHERPA_ONNX_DIR:-}" ]]; then
  EXTRA_CFLAGS+=("-DVOXBAR_WITH_SHERPA_ONNX" "-I${SHERPA_ONNX_DIR}")
  EXTRA_LDFLAGS+=("-L${SHERPA_ONNX_DIR}/lib" "-lsherpa-onnx-c-api")
  if [[ "${SHERPA_COHERE:-0}" == "1" ]]; then
    EXTRA_CFLAGS+=("-DVOXBAR_WITH_SHERPA_COHERE")
  fi
fi

echo "[VoxBar] Building native AI FFI shim for target: $TARGET"
mkdir -p "$OUT_ANDROID" "$OUT_LINUX"

case "$TARGET" in
  linux)
    cc -O2 -shared -fPIC "${EXTRA_CFLAGS[@]}" "$ROOT_DIR/native/voxbar_ffi_shim.c" \
      "${EXTRA_LDFLAGS[@]}" -o "$OUT_LINUX/libvoxbar_ai.so"
    echo "[VoxBar] Built $OUT_LINUX/libvoxbar_ai.so"
    ;;
  android)
    if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
      echo "Set ANDROID_NDK_HOME to compile arm64-v8a libvoxbar_ai.so."
      echo "Example: ANDROID_NDK_HOME=\$HOME/Android/Sdk/ndk/26.3.11579264 $0 android"
      exit 1
    fi
    CLANG="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android29-clang"
    "$CLANG" -O2 -shared -fPIC "${EXTRA_CFLAGS[@]}" "$ROOT_DIR/native/voxbar_ffi_shim.c" \
      "${EXTRA_LDFLAGS[@]}" -o "$OUT_ANDROID/libvoxbar_ai.so"
    echo "[VoxBar] Built $OUT_ANDROID/libvoxbar_ai.so"
    ;;
  ios)
    xcrun --sdk iphoneos clang -arch arm64 -O2 -dynamiclib \
      -install_name "@rpath/libvoxbar_ai.dylib" \
      "${EXTRA_CFLAGS[@]}" "$ROOT_DIR/native/voxbar_ffi_shim.c" \
      "${EXTRA_LDFLAGS[@]}" -o "$ROOT_DIR/ios/Frameworks/libvoxbar_ai.dylib"
    echo "[VoxBar] Built $ROOT_DIR/ios/Frameworks/libvoxbar_ai.dylib"
    ;;
  *)
    echo "Usage: $0 [linux|android|ios]"
    exit 1
    ;;
esac
