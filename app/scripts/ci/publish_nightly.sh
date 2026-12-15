#!/usr/bin/env bash
# CI: updates the rolling `nightly` pre-release in place: the tag moves to
# this commit, the files are replaced and the notes rewritten. Editing a
# release (unlike creating one) notifies nobody, and the nightly never
# disappears in between.
# Usage: publish_nightly.sh <version> <dist dir> <notes file>
# Needs GH_TOKEN (contents: write) and a checkout that can push tags.
set -euo pipefail
VERSION="$1"
DIST="$2"
NOTES="$3"
TITLE="VoxBar nightly $VERSION"

git tag -f nightly "$GITHUB_SHA"
git push -f origin refs/tags/nightly

if gh release view nightly >/dev/null 2>&1; then
  gh release edit nightly --title "$TITLE" --notes-file "$NOTES" \
    --prerelease --latest=false
  # Files this build no longer makes go away; the rest are replaced.
  gh release view nightly --json assets --jq '.assets[].name' | while read -r asset; do
    [[ -f "$DIST/$asset" ]] || gh release delete-asset nightly "$asset" --yes
  done
  gh release upload nightly "$DIST"/* --clobber
else
  gh release create nightly "$DIST"/* --verify-tag --prerelease --latest=false \
    --title "$TITLE" --notes-file "$NOTES"
fi
echo "nightly is $VERSION ($GITHUB_SHA)"
