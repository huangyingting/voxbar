#!/usr/bin/env bash
# Creates the Android STT test environment once:
#   - AVD "voxbar-stt" (Android 15, x86_64, 1080x2400, 4 GB RAM, microphone)
#   - a Python venv with the emulator's gRPC client (for inject_audio.py)
# Needs the Android SDK (ANDROID_HOME, default ~/Android/Sdk) with the
# "system-images;android-35;google_apis;x86_64" image, and uv.
set -euo pipefail
SDK="${ANDROID_HOME:-$HOME/Android/Sdk}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${VOXBAR_STT_ENV:-$HOME/.cache/voxbar-android-stt}"
AVD=voxbar-stt

if ! "$SDK/emulator/emulator" -list-avds | grep -qx "$AVD"; then
  echo no | "$SDK"/cmdline-tools/*/bin/avdmanager create avd -n "$AVD" \
    -k "system-images;android-35;google_apis;x86_64" -d pixel_7 || true
  CFG="$HOME/.android/avd/$AVD.avd/config.ini"
  python3 - "$CFG" <<'PY'
import sys
p = sys.argv[1]
want = {"hw.lcd.width": "1080", "hw.lcd.height": "2400", "hw.lcd.density": "420",
        "hw.ramSize": "4096", "hw.cpu.ncore": "4", "hw.keyboard": "yes",
        "hw.audioInput": "yes", "hw.audioOutput": "yes",
        "disk.dataPartition.size": "12G"}
lines = [l for l in open(p).read().splitlines() if l.split("=")[0] not in want]
open(p, "w").write("\n".join(lines + [f"{k}={v}" for k, v in want.items()]) + "\n")
PY
fi

mkdir -p "$WORK/gen"
[[ -x "$WORK/.venv/bin/python" ]] || uv venv -q --python 3.12 "$WORK/.venv"
uv pip install -q --python "$WORK/.venv/bin/python" grpcio grpcio-tools
cp "$SDK/emulator/lib/emulator_controller.proto" "$WORK/gen/"
"$WORK/.venv/bin/python" -m grpc_tools.protoc -I "$WORK/gen" \
  --python_out="$WORK/gen" --grpc_python_out="$WORK/gen" "$WORK/gen/emulator_controller.proto"
echo "Ready. Start the emulator with $HERE/start_emulator.sh"
