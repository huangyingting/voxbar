#!/usr/bin/env bash
# Starts the "voxbar-stt" emulator for STT tests, with the gRPC port open on
# localhost:8554 for inject_audio.py. Waits for the boot.
#
# Audio injection needs the emulator's audio running, and the emulator only
# brings its audio up with a window and a PulseAudio server; without them
# (-no-window, -no-audio) injection crashes it. On a machine without a
# display this starts a virtual one (Xvfb :99) and points the emulator at
# PulseAudio through an anonymous socket it can always open.
set -euo pipefail
SDK="${ANDROID_HOME:-$HOME/Android/Sdk}"
rm -f "$HOME/.android/avd/voxbar-stt.avd/"*.lock

if [[ -z "${DISPLAY:-}" ]]; then
  export DISPLAY=:99
  if ! xdpyinfo >/dev/null 2>&1; then
    nohup Xvfb :99 -screen 0 1280x1024x24 >/tmp/voxbar-stt-xvfb.log 2>&1 &
    sleep 2
  fi
fi
if [[ ! -S /tmp/pulse-anon.sock ]]; then
  pactl load-module module-native-protocol-unix auth-anonymous=1 \
    socket=/tmp/pulse-anon.sock >/dev/null
fi

PULSE_SERVER=unix:/tmp/pulse-anon.sock nohup "$SDK/emulator/emulator" \
  -avd voxbar-stt -no-snapshot -gpu swiftshader_indirect -no-boot-anim \
  -grpc 8554 > /tmp/voxbar-stt-emulator.log 2>&1 &
until [[ "$("$SDK/platform-tools/adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
  sleep 5
done
echo "Booted. The gRPC port 8554 has no authentication: keep it off the network."
