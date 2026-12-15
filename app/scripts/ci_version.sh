#!/usr/bin/env bash
# CI: the version every build of one run carries. The `version` job works
# it out once (VOXBAR_VERSION: the release's version, v<major>.<minor>.<run>
# or a pushed v* tag) and each build job passes it in; without it (local
# runs) the same rule applies. The run number is the build number, so each
# build installs over the one before.
# Writes VOXBAR_BUILD_ARGS (flutter build flags) to $GITHUB_ENV.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="${VOXBAR_VERSION:-}"
if [[ -z "$NAME" && "${GITHUB_REF:-}" == refs/tags/v* ]]; then
  NAME="${GITHUB_REF_NAME#v}"
fi
if [[ -z "$NAME" ]]; then
  MAJOR_MINOR="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | cut -d'+' -f1 | awk -F. '{print $1 "." $2}')"
  NAME="${MAJOR_MINOR}.${GITHUB_RUN_NUMBER:-0}"
fi
NAME="${NAME#v}"
NAME="${NAME%%-*}"
ARGS="--build-name=${NAME} --build-number=${GITHUB_RUN_NUMBER:-1} --dart-define=VOXBAR_VERSION=${NAME}"
echo "Version: $ARGS"
echo "VOXBAR_BUILD_ARGS=$ARGS" >> "${GITHUB_ENV:-/dev/null}"
