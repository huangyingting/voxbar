#!/usr/bin/env bash
# CI: puts the speech libraries into Runner.app/Frameworks the way the App
# Store accepts them: each shim wrapped as a framework
# (voxbar_sherpa.framework/voxbar_sherpa, which the app loads), plus the
# frameworks they load (crispasr.framework, SherpaOnnxC.framework).
# Usage: ios_frameworks.sh <Runner.app> <staging dir from build_native_runtimes.sh ios> <version>
set -euo pipefail
APP="$1"
STAGED="$2"
VERSION="$3"
SHERPA="$STAGED/libvoxbar_sherpa.dylib"
CRISPASR="$STAGED/libvoxbar_crispasr.dylib"
FW="$APP/Frameworks"
mkdir -p "$FW"

wrap() {
  local dylib="$1" name="$2"
  local dir="$FW/$name.framework"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp "$dylib" "$dir/$name"
  install_name_tool -id "@rpath/$name.framework/$name" "$dir/$name"
  cat > "$dir/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleIdentifier</key><string>com.voxbar.voxbar.${name//_/-}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>15.0</string>
</dict>
</plist>
PLIST
  plutil -lint "$dir/Info.plist" >/dev/null
  nm -gU "$dir/$name" | grep -q voxbar_shim_capabilities
  echo "=== $dir ==="
  otool -L "$dir/$name"
}

wrap "$SHERPA" voxbar_sherpa
wrap "$CRISPASR" voxbar_crispasr
for fw in "$STAGED"/*.framework; do
  rm -rf "${FW:?}/$(basename "$fw")"
  cp -R "$fw" "$FW/"
done
