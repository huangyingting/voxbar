#!/usr/bin/env bash
# CI: starts VoxBar on a virtual display with an empty home and checks it
# is still running 25 seconds later.
# Usage: linux_launch_smoke.sh <command> [args…]
set -euo pipefail
HOME_DIR="$(mktemp -d)"
LOG="$HOME_DIR/voxbar.log"
HOME="$HOME_DIR" XDG_DATA_HOME="$HOME_DIR/.local/share" \
  xvfb-run -a -s "-screen 0 1440x900x24" "$@" > "$LOG" 2>&1 &
PID=$!
sleep 25
if ! kill -0 "$PID" 2>/dev/null; then
  echo "::error::VoxBar exited early"
  cat "$LOG"
  exit 1
fi
# xvfb-run's children: the app itself must be alive too.
if ! pgrep -P "$PID" >/dev/null && ! pgrep -x voxbar >/dev/null; then
  echo "::error::VoxBar isn't running"
  cat "$LOG"
  exit 1
fi
pkill -TERM -P "$PID" || true
kill "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true
tail -20 "$LOG"
echo "VoxBar ran for 25 s."
rm -rf "$HOME_DIR"
