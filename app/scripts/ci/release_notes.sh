#!/usr/bin/env bash
# CI: release notes for the commit being released: the commits since the
# previous stable release (the newest v* tag that isn't this one).
# Usage: release_notes.sh <channel: nightly|stable> <tag> <notarized: true|false>
set -euo pipefail
CHANNEL="$1"
TAG="$2"
NOTARIZED="${3:-false}"
PREV="$(git tag --list 'v*' --sort=-v:refname --merged HEAD | grep -vx "$TAG" | head -n 1 || true)"
RANGE="${PREV:+$PREV..}HEAD"

if [[ "$CHANNEL" == nightly ]]; then
  echo "Built from \`$(git rev-parse --short HEAD)\` on \`main\`. Nightly builds are for testing: the app doesn't offer them as updates."
  echo
fi
echo "## Changes${PREV:+ since $PREV}"
echo
git log --no-merges --format='- %s' "$RANGE" | head -n 200
echo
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
