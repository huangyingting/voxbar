#!/usr/bin/env bash
# Release notes: the commits since the latest release tag, grouped by their
# Conventional Commits type, plus how to install.
# Usage: release_notes.sh <stable|nightly|preview> <tag> [notarized: true|false]
#   preview: only the changes (the Release PR's description).
set -euo pipefail
CHANNEL="$1"
TAG="$2"
NOTARIZED="${3:-false}"
PREV="$(git tag --list 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | grep -vx "$TAG" | head -n 1 || true)"
RANGE="${PREV:+$PREV..}HEAD"

# section <title> <grep flags> <pattern for subjects> [keep: the type too]
section() {
  local lines
  lines="$(git log --no-merges --format='%s (%h)' "$RANGE" | grep "$2" "$3" || true)"
  [[ -z "$lines" ]] && return
  echo "### $1"
  echo
  if [[ "${4:-}" == keep ]]; then
    sed 's/^/- /' <<< "$lines" | head -n 100
  else
    # "feat(server): …" → "**server:** …"; the type is the heading already.
    sed -E 's/^[a-z]+\(([^)]*)\)!?: /- **\1:** /; s/^[a-z]+!?: /- /' <<< "$lines" | head -n 100
  fi
  echo
}

changes() {
  echo "## Changes${PREV:+ since $PREV}"
  echo
  if git log --no-merges --format='%B' "$RANGE" | grep -Eq '^BREAKING CHANGE:|^[a-z]+(\([^)]*\))?!:'; then
    echo "> **Breaking changes**: see the commits marked \`!\` below."
    echo
  fi
  section "Features" -E '^feat(\([^)]*\))?!?:'
  section "Fixes" -E '^fix(\([^)]*\))?!?:'
  section "Performance" -E '^perf(\([^)]*\))?!?:'
  section "Other changes" -Ev '^(feat|fix|perf)(\([^)]*\))?!?:' keep
}

if [[ "$CHANNEL" == preview ]]; then
  changes
  exit 0
fi

if [[ "$CHANNEL" == nightly ]]; then
  echo "Built from \`$(git rev-parse --short HEAD)\` on \`dev\`. Nightly builds are for testing: the app offers them no updates, and offers the next release when it is out."
  echo
fi
changes
echo "## Install"
echo
echo "- **Windows**: \`voxbar-windows-x64-setup.exe\` installs for the current user (or unzip \`voxbar-windows-x64.zip\`)."
if [[ "$NOTARIZED" == true ]]; then
  echo "- **macOS** (Apple Silicon, macOS 13+): open the DMG and drag VoxBar to Applications. To record calls, allow VoxBar under Screen & System Audio Recording when asked."
else
  echo "- **macOS** (Apple Silicon, macOS 13+): open the DMG and drag VoxBar to Applications. VoxBar isn't notarized by Apple yet, so the first time, right-click VoxBar › Open (on macOS 15: try to open it, then System Settings › Privacy & Security › Open Anyway). To record calls, allow VoxBar under Screen & System Audio Recording when asked."
fi
echo "- **Linux** (x86_64): run \`voxbar-linux-x86_64.AppImage\`, or unpack \`voxbar-linux-x64.tar.gz\` and run \`./install.sh\`."
echo "- **Android**: \`app-arm64-v8a-release.apk\` for phones, \`app-x86_64-release.apk\` for Chromebooks and emulators."
echo "- **iOS**: \`voxbar-ios-unsigned.ipa\` is unsigned (for sideloading tools)."
echo
echo "Check a download with \`sha256sum -c SHA256SUMS.txt --ignore-missing\`, or verify where it was built with \`gh attestation verify <file> -R huangyingting/voxbar\`."
