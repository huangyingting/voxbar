#!/usr/bin/env bash
# Measures how much battery VoxBar uses on an Android phone while it records
# (docs/PERFORMANCE.md › Measuring on a phone).
#
#   tool/battery/android_battery.sh start    # resets the battery statistics
#   ... record a meeting with the screen as you want to measure it ...
#   tool/battery/android_battery.sh report   # % per hour and VoxBar's share
#
# For a true drain the phone must not charge: connect adb over Wi-Fi
# (`adb tcpip 5555`, `adb connect <phone-ip>`) and unplug the cable. Over USB
# the report still gives VoxBar's estimated share and CPU time.
set -euo pipefail

PKG="${VOXBAR_PACKAGE:-com.voxbar.voxbar}"
STATE="${TMPDIR:-/tmp}/voxbar-battery-start"

level() { adb shell dumpsys battery | awk -F': ' '/^ *level:/ {print $2; exit}' | tr -d '\r'; }

case "${1:-}" in
  start)
    adb shell dumpsys batterystats --reset >/dev/null
    # Counts as on battery even while a cable is in.
    adb shell dumpsys battery unplug
    echo "$(date +%s) $(level)" > "$STATE"
    echo "Battery at $(level)%. Record, then run: $0 report"
    ;;
  report)
    [[ -f "$STATE" ]] || { echo "Run '$0 start' first."; exit 1; }
    read -r since start_level < "$STATE"
    now_level="$(level)"
    minutes=$(( ($(date +%s) - since) / 60 ))
    echo "Measured for $minutes min: battery $start_level% -> $now_level%"
    if (( minutes > 0 )); then
      awk -v d="$((start_level - now_level))" -v m="$minutes" \
        'BEGIN { printf "Drain: %.1f%% per hour (whole phone)\n", d * 60 / m }'
    fi
    app_id="$(adb shell dumpsys package "$PKG" | awk -F'appId=' '/appId=/ {print $2; exit}' | tr -d '\r ')"
    uid="u0a$((app_id - 10000))"
    stats="$(adb shell dumpsys batterystats --charged "$PKG" | tr -d '\r')"
    echo "VoxBar ($uid), estimated mAh (cpu, foreground service...):"
    grep -E "^ +UID $uid:" <<<"$stats" || echo "  (none recorded)"
    # VoxBar's own section: CPU time, wake locks, time in foreground.
    awk -v u="  $uid:" '$0 == u {f = 1; next} f && /^  [0-9a-z]+:$/ {f = 0} f' <<<"$stats" |
      grep -E "Total cpu time:|Wake lock|Foreground|Total running" || true
    adb shell dumpsys battery reset
    rm -f "$STATE"
    ;;
  *)
    echo "usage: $0 start|report"
    exit 1
    ;;
esac
