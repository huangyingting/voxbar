#!/usr/bin/env bash
# Builds VoxBar's two native speech shims and stages them with the runtimes
# they load, for one platform, the same way for developers and CI:
#   voxbar_sherpa   (sherpa-onnx: SenseVoice, GigaAM, Silero VAD, speakers,
#                    echo cancellation, denoising, audio decoding)
#   voxbar_crispasr (CrispASR: Cohere Transcribe 2.0 / Nano)
# The sherpa-onnx and CrispASR releases come from native/versions.env.
#
# Usage: scripts/build_native_runtimes.sh linux|macos|ios [OUT_DIR]
#   linux  OUT_DIR (default build/native): the shims, libsherpa-onnx-c-api.so,
#          libonnxruntime.so and crispasr/ — the layout of the app bundle's
#          lib/. `VOXBAR_LINUX_NATIVE_DIR=OUT_DIR flutter build linux`
#          bundles it; the native tests use it as VOXBAR_NATIVE_LIB_DIR.
#   macos  OUT_DIR (default build/native): the dylibs for
#          VoxBar.app/Contents/Frameworks (Apple Silicon, macOS 13+).
#   ios    OUT_DIR (default build/native-ios): libvoxbar_sherpa.dylib,
#          libvoxbar_crispasr.dylib and crispasr.framework, for
#          scripts/ci/ios_frameworks.sh (arm64 devices, iOS 15+).
# Android: scripts/build_android_native.sh. Windows: build_native_runtimes.ps1.
# Needs cmake, curl and a C compiler (Xcode on macOS); downloads are cached
# in $VOXBAR_NATIVE_WORK (default /tmp/voxbar-native-<platform>).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLATFORM="${1:?usage: $0 linux|macos|ios [OUT_DIR]}"
# shellcheck source=../native/versions.env
source "$ROOT/native/versions.env"
WORK="${VOXBAR_NATIVE_WORK:-/tmp/voxbar-native-$PLATFORM}"
SHERPA_RAW="https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$SHERPA_VERSION"
SHERPA_DL="https://github.com/k2-fsa/sherpa-onnx/releases/download/$SHERPA_VERSION"
CRISP_RAW="https://raw.githubusercontent.com/CrispStrobe/CrispASR/$CRISPASR_VERSION"
CRISP_DL="https://github.com/CrispStrobe/CrispASR/releases/download/$CRISPASR_VERSION"
mkdir -p "$WORK"

# fetch <url> <dir> [tar flags]: unpacks a release archive once.
fetch() {
  [[ -f "$2/.done" ]] && return
  rm -rf "$2" && mkdir -p "$2"
  echo "Downloading $1"
  # shellcheck disable=SC2086 # the flags are several words
  curl -fsSL --retry 3 "$1" | tar ${3:--x} -C "$2"
  touch "$2/.done"
}

sherpa_header() {
  mkdir -p "$WORK/sherpa-inc/sherpa-onnx/c-api"
  curl -fsSL --retry 3 "$SHERPA_RAW/sherpa-onnx/c-api/c-api.h" \
    -o "$WORK/sherpa-inc/sherpa-onnx/c-api/c-api.h"
}

# shim <target> <cmake args…>: configures and builds voxbar_<target>.
shim() {
  local target="$1"
  shift
  cmake -S "$ROOT/native" -B "$WORK/build-$target" -DCMAKE_BUILD_TYPE=Release \
    -DVOXBAR_TARGET="$target" "${CMAKE_PLATFORM[@]}" "$@"
  cmake --build "$WORK/build-$target" -j
}

case "$PLATFORM" in
  linux)
    OUT="${2:-$ROOT/build/native}"
    CMAKE_PLATFORM=()
    command -v ninja >/dev/null && CMAKE_PLATFORM=(-G Ninja)
    fetch "$SHERPA_DL/sherpa-onnx-$SHERPA_VERSION-linux-x64-shared-no-tts-lib.tar.bz2" \
      "$WORK/sherpa" "-xj --strip-components=1"
    fetch "$CRISP_DL/libcrispasr-linux-x86_64.tar.gz" "$WORK/crispasr" "-xz --strip-components=1"
    sherpa_header
    shim sherpa -DVOXBAR_SHERPA_INCLUDE_DIR="$WORK/sherpa-inc" \
      -DVOXBAR_SHERPA_LIBS="$WORK/sherpa/lib/libsherpa-onnx-c-api.so"
    shim crispasr -DVOXBAR_CRISPASR_INCLUDE_DIR="$WORK/crispasr/include" \
      -DVOXBAR_CRISPASR_LIBS="$WORK/crispasr/lib/libcrispasr.so"
    mkdir -p "$OUT/crispasr"
    cp "$WORK/build-sherpa/libvoxbar_sherpa.so" "$WORK/build-crispasr/libvoxbar_crispasr.so" "$OUT/"
    cp -a "$WORK"/sherpa/lib/libsherpa-onnx-c-api.so* "$WORK"/sherpa/lib/libonnxruntime.so* "$OUT/"
    cp -a "$WORK"/crispasr/lib/* "$OUT/crispasr/"
    ;;
  macos)
    OUT="${2:-$ROOT/build/native}"
    CMAKE_PLATFORM=(-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0)
    fetch "$SHERPA_DL/sherpa-onnx-$SHERPA_VERSION-osx-arm64-shared-no-tts-lib.tar.bz2" \
      "$WORK/sherpa" "-xj --strip-components=1"
    fetch "$CRISP_DL/libcrispasr-macos-arm64.tar.gz" "$WORK/crispasr" "-xz --strip-components=1"
    sherpa_header
    mkdir -p "$WORK/crispasr-inc"
    curl -fsSL --retry 3 "$CRISP_RAW/include/crispasr_session.h" -o "$WORK/crispasr-inc/crispasr_session.h"
    shim sherpa -DVOXBAR_SHERPA_INCLUDE_DIR="$WORK/sherpa-inc" \
      -DVOXBAR_SHERPA_LIBS="$WORK/sherpa/lib/libsherpa-onnx-c-api.dylib"
    shim crispasr -DVOXBAR_CRISPASR_INCLUDE_DIR="$WORK/crispasr-inc" \
      -DVOXBAR_CRISPASR_LIBS="$WORK/crispasr/lib/libcrispasr.dylib"
    mkdir -p "$OUT"
    cp "$WORK/build-sherpa/libvoxbar_sherpa.dylib" "$WORK/build-crispasr/libvoxbar_crispasr.dylib" "$OUT/"
    cp -a "$WORK/sherpa/lib/libsherpa-onnx-c-api.dylib" "$WORK"/sherpa/lib/libonnxruntime*.dylib "$OUT/"
    cp -a "$WORK"/crispasr/lib/*.dylib "$OUT/"
    ;;
  ios)
    OUT="${2:-$ROOT/build/native-ios}"
    CMAKE_PLATFORM=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0)
    # sherpa-onnx's static iOS libraries, linked into a self-contained shim.
    fetch "$SHERPA_DL/sherpa-onnx-$SHERPA_VERSION-ios-no-tts.tar.bz2" "$WORK/sherpa" "-xj"
    SHERPA_A="$(find "$WORK/sherpa" -path '*/ios-arm64/*.a' -name '*sherpa-onnx*' | head -n 1)"
    ORT_A="$(find "$WORK/sherpa" -path '*/ios-arm64/*.a' -name '*onnxruntime*' | head -n 1 || true)"
    if [[ -z "$ORT_A" ]]; then
      fetch "https://github.com/csukuangfj/onnxruntime-libs/releases/download/$ORT_IOS_VERSION/onnxruntime.xcframework-${ORT_IOS_VERSION#v}.tar.bz2" \
        "$WORK/ort" "-xj"
      ORT_A="$(find "$WORK/ort" -path '*/ios-arm64/*.a' -name '*onnxruntime*' | head -n 1)"
    fi
    [[ -n "$SHERPA_A" && -n "$ORT_A" ]] || { echo "sherpa-onnx iOS libraries not found"; exit 1; }
    # CrispASR's iOS framework.
    if [[ ! -f "$WORK/crispasr/.done" ]]; then
      rm -rf "$WORK/crispasr" && mkdir -p "$WORK/crispasr"
      curl -fsSL --retry 3 "$CRISP_DL/crispasr-$CRISPASR_VERSION-xcframework.zip" -o "$WORK/crispasr.zip"
      unzip -q "$WORK/crispasr.zip" 'crispasr.xcframework/ios-arm64/*' -d "$WORK/crispasr"
      touch "$WORK/crispasr/.done"
    fi
    CRISP_FW="$(find "$WORK/crispasr" -type d -name 'crispasr.framework' | head -n 1)"
    sherpa_header
    mkdir -p "$WORK/crispasr-inc"
    curl -fsSL --retry 3 "$CRISP_RAW/include/crispasr_session.h" -o "$WORK/crispasr-inc/crispasr_session.h"
    shim sherpa -DVOXBAR_SHERPA_INCLUDE_DIR="$WORK/sherpa-inc" \
      -DVOXBAR_SHERPA_LIBS="$SHERPA_A;$ORT_A"
    shim crispasr -DVOXBAR_CRISPASR_INCLUDE_DIR="$WORK/crispasr-inc" \
      -DVOXBAR_CRISPASR_LIBS="$CRISP_FW/crispasr"
    mkdir -p "$OUT"
    cp "$WORK/build-sherpa/libvoxbar_sherpa.dylib" "$WORK/build-crispasr/libvoxbar_crispasr.dylib" "$OUT/"
    rm -rf "$OUT/crispasr.framework"
    cp -R "$CRISP_FW" "$OUT/"
    ;;
  *)
    echo "usage: $0 linux|macos|ios [OUT_DIR]"
    exit 1
    ;;
esac

echo "Staged in $OUT:"
ls -la "$OUT"
