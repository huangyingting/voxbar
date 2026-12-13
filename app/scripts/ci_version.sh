#!/usr/bin/env bash
# CI: the version every build of one run carries, matching the release tag
# (v<major>.<minor>.<run number>, or the pushed v* tag), with the run number
# as the build number so each release installs over the one before.
# Writes VOXBAR_BUILD_ARGS (flutter build flags) to $GITHUB_ENV.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${GITHUB_REF:-}" == refs/tags/v* ]]; then
  NAME="${GITHUB_REF_NAME#v}"
else
  MAJOR_MINOR="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | cut -d'+' -f1 | awk -F. '{print $1 "." $2}')"
  NAME="${MAJOR_MINOR}.${GITHUB_RUN_NUMBER:-0}"
fi
NAME="${NAME%%-*}"
ARGS="--build-name=${NAME} --build-number=${GITHUB_RUN_NUMBER:-1} --dart-define=VOXBAR_VERSION=${NAME}"
echo "Version: $ARGS"
echo "VOXBAR_BUILD_ARGS=$ARGS" >> "${GITHUB_ENV:-/dev/null}"
