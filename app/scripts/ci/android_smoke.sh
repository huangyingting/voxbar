#!/usr/bin/env bash
# CI: installs a release APK on the running emulator, starts VoxBar and
# checks that it is still running half a minute later with no crash in the
# log. Leaves a screenshot and the log in $OUT.
# Usage: android_smoke.sh <apk> [out-dir]
set -euo pipefail
APK="$1"
OUT="${2:-android-smoke}"
PKG=com.voxbar.voxbar
mkdir -p "$OUT"

adb wait-for-device
# -g grants the runtime permissions, so no permission dialog covers the app.
adb install -r -g "$APK"
adb logcat -c
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null

fail() {
  echo "::error::$1"
  adb logcat -d > "$OUT/logcat.txt" || true
  adb exec-out screencap -p > "$OUT/screen.png" || true
  grep -E "AndroidRuntime|DEBUG|libc|flutter|$PKG" "$OUT/logcat.txt" | tail -80 || true
  exit 1
}

for _ in $(seq 1 30); do
  sleep 1
  adb shell pidof "$PKG" >/dev/null 2>&1 && break
done
adb shell pidof "$PKG" >/dev/null 2>&1 || fail "VoxBar didn't start"
PID="$(adb shell pidof "$PKG" | tr -d '\r')"
sleep 30
NOW="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r' || true)"
[[ "$NOW" == "$PID" ]] || fail "VoxBar stopped or restarted (pid $PID, now '${NOW:-none}')"

adb logcat -d > "$OUT/logcat.txt"
if grep -E "FATAL EXCEPTION|Fatal signal|ANR in $PKG" "$OUT/logcat.txt" | grep -q .; then
  fail "a crash or ANR was logged"
fi
# VoxBar is the app in front (not an error or "isn't responding" dialog).
adb shell dumpsys activity activities | grep -E "ResumedActivity" | grep -q "$PKG" \
  || fail "VoxBar isn't the resumed activity"
adb exec-out screencap -p > "$OUT/screen.png"
echo "VoxBar ran for 30 s on the emulator (pid $PID) without crashing."
