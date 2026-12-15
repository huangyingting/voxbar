#!/usr/bin/env bash
# CI: signs the archived app for the App Store and uploads it to
# TestFlight. Signing is automatic: Xcode creates or fetches the
# certificate's provisioning profile with the App Store Connect API key.
# Needs IOS_DIST_CERT_P12_BASE64, IOS_DIST_CERT_PASSWORD, APPLE_TEAM_ID,
# ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8_BASE64.
# Usage: ios_testflight.sh <Runner.xcarchive>
set -euo pipefail
ARCHIVE="$1"

KEYCHAIN="$RUNNER_TEMP/voxbar-ios.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
echo "$IOS_DIST_CERT_P12_BASE64" | base64 --decode > "$RUNNER_TEMP/dist.p12"
security import "$RUNNER_TEMP/dist.p12" -P "$IOS_DIST_CERT_PASSWORD" \
  -A -t cert -f pkcs12 -k "$KEYCHAIN"
rm -f "$RUNNER_TEMP/dist.p12"
security set-key-partition-list -S apple-tool:,apple: -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
# shellcheck disable=SC2046
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')

KEY="$RUNNER_TEMP/AuthKey_${ASC_KEY_ID}.p8"
echo "$ASC_KEY_P8_BASE64" | base64 --decode > "$KEY"

cat > "$RUNNER_TEMP/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$RUNNER_TEMP/ExportOptions.plist" \
  -exportPath "$RUNNER_TEMP/ios-export" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"
rm -f "$KEY"
echo "Uploaded to App Store Connect; it appears in TestFlight once Apple has processed it."
