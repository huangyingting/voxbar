#!/usr/bin/env bash
# CI: signs the DMG, has Apple notarize it and staples the ticket, with an
# App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8_BASE64).
# Usage: macos_notarize.sh <dmg>
set -euo pipefail
DMG="$1"
KEY="$RUNNER_TEMP/AuthKey_${ASC_KEY_ID}.p8"
echo "$ASC_KEY_P8_BASE64" | base64 --decode > "$KEY"
codesign --force --timestamp --sign "$MACOS_SIGN_IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --key "$KEY" --key-id "$ASC_KEY_ID" \
  --issuer "$ASC_ISSUER_ID" --wait --timeout 30m
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
rm -f "$KEY"
