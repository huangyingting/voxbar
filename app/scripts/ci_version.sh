#!/usr/bin/env bash
# CI: the version every build of one run carries. The `version` job works
# it out once (VOXBAR_VERSION: "1.6.0" for a release, "1.6.0-dev.83" for a
# nightly) and each build job passes it in; without it (local runs) builds
# are "0.0.0-dev". Platforms want plain numbers for the build name, so the
# pre-release part only shows in the app (Settings › About). The run number
# is the build number, so each build installs over the one before.
# Writes VOXBAR_BUILD_ARGS (flutter build flags) to $GITHUB_ENV.
set -euo pipefail
VERSION="${VOXBAR_VERSION:-0.0.0-dev}"
VERSION="${VERSION#v}"
NAME="${VERSION%%-*}"
ARGS="--build-name=${NAME} --build-number=${GITHUB_RUN_NUMBER:-1} --dart-define=VOXBAR_VERSION=${VERSION}"
echo "Version: $ARGS"
echo "VOXBAR_BUILD_ARGS=$ARGS" >> "${GITHUB_ENV:-/dev/null}"
