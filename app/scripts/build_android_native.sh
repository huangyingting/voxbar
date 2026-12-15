#!/usr/bin/env bash
# Builds VoxBar's two native speech libraries for Android and copies them,
# with their runtime dependencies, into android/app/src/main/jniLibs/<abi>:
#   libvoxbar_sherpa.so   + libsherpa-onnx-c-api.so + libonnxruntime.so
#                           (SenseVoice, GigaAM, Silero VAD, diarization)
#   libvoxbar_crispasr.so (CrispASR, statically linked: Cohere Transcribe)
#
# Usage: scripts/build_android_native.sh [abi ...]
#   abi: arm64-v8a (phones, default) and/or x86_64 (the emulator)
# Needs the Android NDK (ANDROID_NDK_HOME, or the newest in
# $ANDROID_HOME/ndk), cmake, ninja, curl and git.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ABIS=("${@:-arm64-v8a}")
WORK="${VOXBAR_ANDROID_BUILD_ROOT:-/tmp/voxbar-android-native}"
# shellcheck source=../native/versions.env
source "$ROOT_DIR/native/versions.env"

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
NDK="${ANDROID_NDK_HOME:-$(ls -d "$SDK"/ndk/* 2>/dev/null | sort -V | tail -n 1)}"
TOOLCHAIN="$NDK/build/cmake/android.toolchain.cmake"
[[ -f "$TOOLCHAIN" ]] || { echo "Android NDK not found (set ANDROID_NDK_HOME)."; exit 1; }
CMAKE_BIN="$(command -v cmake || ls -d "$SDK"/cmake/*/bin/cmake | sort -V | tail -n 1)"
NINJA_BIN="$(command -v ninja || ls -d "$SDK"/cmake/*/bin/ninja | sort -V | tail -n 1)"
mkdir -p "$WORK"

# sherpa-onnx: prebuilt Android libraries (all ABIs) and its C API header.
SHERPA_DIR="$WORK/sherpa-$SHERPA_VERSION"
if [[ ! -d "$SHERPA_DIR/lib" ]]; then
  mkdir -p "$SHERPA_DIR/lib" "$SHERPA_DIR/include/sherpa-onnx/c-api"
  curl -fsSL "https://github.com/k2-fsa/sherpa-onnx/releases/download/$SHERPA_VERSION/sherpa-onnx-$SHERPA_VERSION-android.tar.bz2" \
    | tar -xj -C "$SHERPA_DIR/lib"
  curl -fsSL "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$SHERPA_VERSION/sherpa-onnx/c-api/c-api.h" \
    -o "$SHERPA_DIR/include/sherpa-onnx/c-api/c-api.h"
fi

# CrispASR sources.
CRISP_SRC="$WORK/CrispASR-$CRISPASR_VERSION"
if [[ ! -d "$CRISP_SRC" ]]; then
  git clone --depth 1 --branch "$CRISPASR_VERSION" https://github.com/CrispStrobe/CrispASR.git "$CRISP_SRC"
  git -C "$CRISP_SRC" submodule update --init --depth 1 ggml third_party/c2pa-audio
fi

for ABI in "${ABIS[@]}"; do
  echo "=== $ABI ==="
  ANDROID_ARGS=(
    -G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA_BIN"
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN"
    -DANDROID_ABI="$ABI" -DANDROID_PLATFORM=android-24
    -DCMAKE_BUILD_TYPE=Release
  )
  SHERPA_ABI_DIR="$(find "$SHERPA_DIR/lib" -type d -path "*/$ABI" | head -n 1)"
  [[ -n "$SHERPA_ABI_DIR" ]] || { echo "sherpa-onnx has no $ABI libraries"; exit 1; }

  "$CMAKE_BIN" -S "$ROOT_DIR/native" -B "$WORK/build-$ABI-sherpa" "${ANDROID_ARGS[@]}" \
    -DVOXBAR_TARGET=sherpa \
    -DVOXBAR_SHERPA_INCLUDE_DIR="$SHERPA_DIR/include" \
    -DVOXBAR_SHERPA_LIBS="$SHERPA_ABI_DIR/libsherpa-onnx-c-api.so"
  "$CMAKE_BIN" --build "$WORK/build-$ABI-sherpa" -j

  # CrispASR as static libraries (no .so.1 symlinks, which an APK can't
  # hold), linked into the shim.
  "$CMAKE_BIN" -S "$CRISP_SRC" -B "$WORK/build-$ABI-crispasr-core" "${ANDROID_ARGS[@]}" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_CXX_SCAN_FOR_MODULES=OFF -DCMAKE_CXX_MODULE_STD=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_OpenMP=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_BLAS=ON -DCMAKE_DISABLE_FIND_PACKAGE_CBLAS=ON \
    -DBUILD_SHARED_LIBS=OFF \
    -DCRISPASR_BUILD_TESTS=OFF -DCRISPASR_BUILD_EXAMPLES=OFF \
    -DCRISPASR_BUILD_SERVER=OFF -DCRISPASR_BUILD_SCNET_PROBE=OFF \
    -DCRISPASR_OPUS=OFF -DCRISPASR_OPUS_FETCH=OFF \
    -DCRISPASR_AMR=OFF -DCRISPASR_AMR_FETCH=OFF \
    -DCRISPASR_NO_C2PA_NATIVE=ON -DCRISPASR_MEL_BLAS=OFF \
    -DCRISPASR_CURL=OFF -DCRISPASR_SDL2=OFF -DCRISPASR_FFMPEG=OFF \
    -DCRISPASR_MEDIA_NDK=OFF -DCRISPASR_COREML=OFF \
    -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_STATIC=ON -DGGML_BACKEND_DL=OFF
  "$CMAKE_BIN" --build "$WORK/build-$ABI-crispasr-core" --target crispasr-lib -j
  CRISP_LIBS="$(find "$WORK/build-$ABI-crispasr-core" -name '*.a' | sort | paste -sd ';' -)"
  "$CMAKE_BIN" -S "$ROOT_DIR/native" -B "$WORK/build-$ABI-crispasr" "${ANDROID_ARGS[@]}" \
    -DVOXBAR_TARGET=crispasr \
    -DVOXBAR_CRISPASR_INCLUDE_DIR="$CRISP_SRC/include" \
    -DVOXBAR_CRISPASR_LIBS="$CRISP_LIBS"
  "$CMAKE_BIN" --build "$WORK/build-$ABI-crispasr" -j

  OUT="$ROOT_DIR/android/app/src/main/jniLibs/$ABI"
  mkdir -p "$OUT"
  cp "$WORK/build-$ABI-sherpa/libvoxbar_sherpa.so" "$OUT/"
  cp "$SHERPA_ABI_DIR/libsherpa-onnx-c-api.so" "$SHERPA_ABI_DIR/libonnxruntime.so" "$OUT/"
  cp "$WORK/build-$ABI-crispasr/libvoxbar_crispasr.so" "$OUT/"
  ls -lh "$OUT"
done
