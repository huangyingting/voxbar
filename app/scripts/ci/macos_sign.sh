#!/usr/bin/env bash
# CI: signs VoxBar.app and everything inside it.
# With a Developer ID certificate (MACOS_CERT_P12_BASE64 and
# MACOS_CERT_PASSWORD) it signs with the hardened runtime and a timestamp,
# ready for notarization, and writes the identity to $GITHUB_ENV as
# MACOS_SIGN_IDENTITY. Without one it signs ad hoc.
# Usage: macos_sign.sh <VoxBar.app> <entitlements.plist>
set -euo pipefail
APP="$1"
ENTITLEMENTS="$2"
FW="$APP/Contents/Frameworks"

if [[ -z "${MACOS_CERT_P12_BASE64:-}" ]]; then
  echo "No Developer ID certificate: signing ad hoc."
  find "$FW" -name '*.dylib' -type f -exec codesign --force --sign - {} \;
  codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
  exit 0
fi

KEYCHAIN="$RUNNER_TEMP/voxbar-signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
echo "$MACOS_CERT_P12_BASE64" | base64 --decode > "$RUNNER_TEMP/developer-id.p12"
security import "$RUNNER_TEMP/developer-id.p12" -P "$MACOS_CERT_PASSWORD" \
  -A -t cert -f pkcs12 -k "$KEYCHAIN"
rm -f "$RUNNER_TEMP/developer-id.p12"
security set-key-partition-list -S apple-tool:,apple: -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
# shellcheck disable=SC2046
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')
IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" \
  | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -n 1)"
if [[ -z "$IDENTITY" ]]; then
  echo "::error::The certificate isn't a Developer ID Application certificate."
  exit 1
fi
echo "Signing with: $IDENTITY"
echo "MACOS_SIGN_IDENTITY=$IDENTITY" >> "${GITHUB_ENV:-/dev/null}"

sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }
# Inside out: loose libraries, then frameworks, then the app.
find "$FW" -name '*.dylib' -type f | while read -r lib; do sign "$lib"; done
find "$FW" -maxdepth 1 -name '*.framework' -type d | while read -r fw; do sign "$fw"; done
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
