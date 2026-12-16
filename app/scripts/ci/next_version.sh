#!/usr/bin/env bash
# The next release version, from the commits since the latest release tag
# (Conventional Commits): "BREAKING CHANGE:" or "type!:" bumps the major
# version, "feat:" the minor one, anything else the patch. RELEASE_BUMP
# (major|minor|patch, from a release:* label on the Release PR) overrides.
# Prints: <next version> <bump> <latest tag or "none">
# Usage: next_version.sh            (from the repository, with full history)
set -euo pipefail
LAST="$(git tag --list 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 || true)"
if [[ -n "$LAST" ]]; then
  RANGE="$LAST..HEAD"
  IFS=. read -r MAJOR MINOR PATCH <<< "${LAST#v}"
else
  RANGE="HEAD"
  MAJOR=0; MINOR=0; PATCH=0
fi
LOG="$(git log --no-merges --format='%s%n%b' "$RANGE")"
BUMP="${RELEASE_BUMP:-}"
if [[ -z "$BUMP" ]]; then
  if grep -Eq '^BREAKING CHANGE:|^[a-z]+(\([^)]*\))?!:' <<< "$LOG"; then
    BUMP="major"
  elif grep -Eq '^feat(\([^)]*\))?:' <<< "$LOG"; then
    BUMP="minor"
  else
    BUMP="patch"
  fi
fi
case "$BUMP" in
  major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
  minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
  patch) PATCH=$((PATCH + 1)) ;;
  *) echo "RELEASE_BUMP must be major, minor or patch, not '$BUMP'" >&2; exit 1 ;;
esac
while git rev-parse -q --verify "refs/tags/v$MAJOR.$MINOR.$PATCH" >/dev/null; do
  PATCH=$((PATCH + 1))
done
echo "$MAJOR.$MINOR.$PATCH $BUMP ${LAST:-none}"
