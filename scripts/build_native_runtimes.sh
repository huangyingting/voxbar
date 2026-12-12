#!/usr/bin/env bash
# Builds the 4 isolated ABI-stable native FFI shims via native/CMakeLists.txt:
#   - voxbar_whisper  (whisper.cpp)
#   - voxbar_llm      (llama.cpp)
#   - voxbar_sherpa   (sherpa-onnx: Parakeet/Canary/SenseVoice/GigaAM/Cohere)
#   - voxbar_crispasr (CrispASR: Qwen3-ASR / FireRedASR / Cohere / GLM-ASR)
#
# Optional environment variables to enable specific native backends:
#   WHISPER_DIR=/path/to/whisper.cpp
#   LLAMA_DIR=/path/to/llama.cpp
#   SHERPA_INCLUDE_DIR=/path/to/sherpa-inc  SHERPA_LIBS=/path/to/libsherpa-onnx-c-api.so
#   CRISPASR_DIR=/path/to/CrispASR          (static build from source)
#   CRISPASR_INCLUDE_DIR=/path/to/include   CRISPASR_LIBS=/path/to/libcrispasr.so
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PLATFORM="${1:-linux}"
BUILD_ROOT="${VOXBAR_NATIVE_BUILD_ROOT:-/tmp/voxbar-native-build-$PLATFORM}"
OUT_ANDROID="$ROOT_DIR/android/app/src/main/jniLibs/arm64-v8a"
OUT_LINUX="$ROOT_DIR/build/native"
OUT_IOS="$ROOT_DIR/ios/Frameworks"

CMAKE_COMMON=(-DCMAKE_BUILD_TYPE=Release)
case "$PLATFORM" in
  linux)
    mkdir -p "$OUT_LINUX"
    OUT_DIR="$OUT_LINUX"
    EXT="so"
    PREFIX="lib"
    ;;
  android)
    if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
      echo "Set ANDROID_NDK_HOME to compile arm64-v8a libraries."
      echo "Example: ANDROID_NDK_HOME=\$HOME/Android/Sdk/ndk/26.3.11579264 $0 android"
      exit 1
    fi
    mkdir -p "$OUT_ANDROID"
    OUT_DIR="$OUT_ANDROID"
    EXT="so"
    PREFIX="lib"
    CMAKE_COMMON+=(
      -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake"
      -DANDROID_ABI=arm64-v8a
      -DANDROID_PLATFORM=android-24
    )
    ;;
  ios)
    mkdir -p "$OUT_IOS"
    OUT_DIR="$OUT_IOS"
    EXT="dylib"
    PREFIX="lib"
    CMAKE_COMMON+=(
      -DCMAKE_SYSTEM_NAME=iOS
      -DCMAKE_OSX_ARCHITECTURES=arm64
      -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0
    )
    ;;
  *)
    echo "Usage: $0 [linux|android|ios]"
    exit 1
    ;;
esac

build_target() {
  local target="$1"
  shift
  local bdir="$BUILD_ROOT/$target"
  echo "[VoxBar] Building voxbar_${target} for ${PLATFORM}..."
  cmake -S "$ROOT_DIR/native" -B "$bdir" "${CMAKE_COMMON[@]}" -DVOXBAR_TARGET="$target" "$@"
  cmake --build "$bdir" -j
  cp -f "$bdir/${PREFIX}voxbar_${target}.${EXT}" "$OUT_DIR/"
  echo "[VoxBar] Built $OUT_DIR/${PREFIX}voxbar_${target}.${EXT}"
}

WHISPER_ARGS=()
[[ -n "${WHISPER_DIR:-}" ]] && WHISPER_ARGS+=(-DVOXBAR_WHISPER_DIR="$WHISPER_DIR")
build_target whisper "${WHISPER_ARGS[@]}"

LLM_ARGS=()
[[ -n "${LLAMA_DIR:-}" ]] && LLM_ARGS+=(-DVOXBAR_LLAMA_DIR="$LLAMA_DIR")
build_target llm "${LLM_ARGS[@]}"

SHERPA_ARGS=()
[[ -n "${SHERPA_INCLUDE_DIR:-}" ]] && SHERPA_ARGS+=(-DVOXBAR_SHERPA_INCLUDE_DIR="$SHERPA_INCLUDE_DIR")
[[ -n "${SHERPA_LIBS:-}" ]] && SHERPA_ARGS+=(-DVOXBAR_SHERPA_LIBS="$SHERPA_LIBS")
build_target sherpa "${SHERPA_ARGS[@]}"

CRISP_ARGS=()
if [[ -n "${CRISPASR_INCLUDE_DIR:-}" && -n "${CRISPASR_LIBS:-}" ]]; then
  CRISP_ARGS+=(-DVOXBAR_CRISPASR_INCLUDE_DIR="$CRISPASR_INCLUDE_DIR" -DVOXBAR_CRISPASR_LIBS="$CRISPASR_LIBS")
elif [[ -n "${CRISPASR_DIR:-}" ]]; then
  CRISP_ARGS+=(-DVOXBAR_CRISPASR_DIR="$CRISPASR_DIR")
fi
build_target crispasr "${CRISP_ARGS[@]}"

